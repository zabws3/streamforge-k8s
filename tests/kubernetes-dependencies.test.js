"use strict";

const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const { test } = require("node:test");

const environments = {
    DEV: {
        context: "k3d-dev",
        namespace: "dev"
    },
    PRO: {
        context: "k3d-pro",
        namespace: "pro"
    }
};

const healthProbe = `
(async () => {
    try {
        const response = await fetch("http://127.0.0.1:3000/health", {
            signal: AbortSignal.timeout(5000)
        });
        const body = await response.json();
        if (response.status !== 200) {
            throw new Error("/health returned HTTP " + response.status);
        }
        if (body.database !== "connected") {
            throw new Error("/health did not confirm MySQL");
        }
        if (body.cache !== process.env.EXPECTED_CACHE) {
            throw new Error("/health cache state was " + body.cache);
        }
        console.log("/health confirms database=" + body.database + ", cache=" + body.cache);
    } catch (error) {
        console.error("Health probe failed:", error.message);
        process.exitCode = 1;
    }
})();
`;

const mysqlProbe = `
const db = require("/app/src/db");
(async () => {
    try {
        const [rows] = await db.query("SELECT 1 AS result");
        if (Number(rows[0]?.result) !== 1) {
            throw new Error("MySQL SELECT 1 returned an unexpected value");
        }
        console.log("MySQL SELECT 1 returned 1");
    } finally {
        await db.end();
    }
})().catch(error => {
    console.error("MySQL probe failed:", error.message);
    process.exitCode = 1;
});
`;

const redisProbe = `
const { randomUUID } = require("node:crypto");
const { client, connectRedis, disconnectRedis } = require("/app/src/cache");
const timeout = setTimeout(() => {
    console.error("Redis probe timed out");
    process.exit(1);
}, 10000);
(async () => {
    let key;
    try {
        if (!process.env.REDIS_HOST || !process.env.REDIS_PORT) {
            throw new Error("Redis environment is missing");
        }
        if (!await connectRedis() || !client.isReady) {
            throw new Error("Redis client did not become ready");
        }
        if (await client.ping() !== "PONG") {
            throw new Error("Redis PING did not return PONG");
        }

        key = "streamforge:test:" + randomUUID();
        const value = randomUUID();
        await client.setEx(key, 30, value);
        if (await client.get(key) !== value) {
            throw new Error("Redis SET/GET round-trip did not match");
        }
        await client.del(key);
        key = undefined;
        console.log("Redis PING and SET/GET round-trip passed");
        await disconnectRedis();
        clearTimeout(timeout);
    } catch (error) {
        console.error("Redis probe failed:", error.message);
        process.exit(1);
    }
})();
`;

function readyPods(environment) {
    const result = spawnSync("kubectl", [
        "--context", environment.context,
        "get", "pods",
        "-n", environment.namespace,
        "-l", "app=streamforge",
        "-o", "json"
    ], {
        encoding: "utf8",
        timeout: 30000
    });

    assert.equal(result.error, undefined, result.error?.message);
    assert.equal(
        result.status,
        0,
        result.stderr || `kubectl get pods exited ${result.status}`
    );

    const pods = JSON.parse(result.stdout).items
        .filter(pod => pod.status.phase === "Running" &&
            pod.status.containerStatuses?.some(
                container => container.name === "streamforge" && container.ready
            ))
        .map(pod => pod.metadata.name);

    assert.ok(pods.length > 0, `No ready StreamForge Pods in ${environment.namespace}`);
    return pods;
}

function runProbe(environment, pod, script, overrides = {}) {
    const args = [
        "--context", environment.context,
        "exec", "-n", environment.namespace, pod, "--"
    ];

    if (Object.keys(overrides).length > 0) {
        args.push("env", ...Object.entries(overrides).map(([key, value]) => `${key}=${value}`));
    }

    args.push("node", "-e", script);
    return spawnSync("kubectl", args, {
        encoding: "utf8",
        timeout: 20000
    });
}

function assertProbePasses(environment, pod, script, label, overrides = {}) {
    const result = runProbe(environment, pod, script, overrides);
    assert.equal(result.error, undefined, `${label}: ${result.error?.message || ""}`);
    assert.equal(
        result.status,
        0,
        `${label} failed in ${pod}:\n${result.stderr || result.stdout}`
    );
    console.log(`${environment.namespace}/${pod}: ${result.stdout.trim()}`);
}

function assertProbeFails(environment, pod, script, overrides, label) {
    const result = runProbe(environment, pod, script, overrides);
    assert.equal(result.error, undefined, `${label}: ${result.error?.message || ""}`);
    assert.equal(
        result.status,
        1,
        `${label} should fail with an unreachable dependency:\n${result.stdout}\n${result.stderr}`
    );
    console.log(`${label}: failed as expected (exit ${result.status})`);
}

for (const [name, environment, expectedCache] of [
    ["DEV", environments.DEV, "disabled"],
    ["PRO", environments.PRO, "connected"]
]) {
    test(`${name}: /health confirms MySQL and configured dependencies on every replica`, () => {
        for (const pod of readyPods(environment)) {
            assertProbePasses(
                environment,
                pod,
                healthProbe,
                `${name} /health`,
                { EXPECTED_CACHE: expectedCache }
            );
        }
    });
}

test("DEV: real MySQL SELECT 1 from every ready replica", () => {
    const environment = environments.DEV;
    for (const pod of readyPods(environment)) {
        assertProbePasses(environment, pod, mysqlProbe, "DEV MySQL SELECT 1");
    }
});

test("PRO: real MySQL SELECT 1 from every ready replica", () => {
    const environment = environments.PRO;
    for (const pod of readyPods(environment)) {
        assertProbePasses(environment, pod, mysqlProbe, "PRO MySQL SELECT 1");
    }
});

test("PRO: Redis PING and SET/GET round-trip from every ready replica", () => {
    const environment = environments.PRO;
    for (const pod of readyPods(environment)) {
        assertProbePasses(environment, pod, redisProbe, "PRO Redis round-trip");
    }
});

test("DEV: MySQL query probe fails with an unreachable MySQL endpoint", () => {
    const environment = environments.DEV;
    const pod = readyPods(environment)[0];
    assertProbeFails(
        environment,
        pod,
        mysqlProbe,
        { MYSQL_HOST: "127.0.0.1", MYSQL_PORT: "1" },
        "DEV MySQL failure check"
    );
});

test("PRO: Redis probe fails with an unreachable Redis endpoint", () => {
    const environment = environments.PRO;
    const pod = readyPods(environment)[0];
    assertProbeFails(
        environment,
        pod,
        redisProbe,
        { REDIS_HOST: "127.0.0.1", REDIS_PORT: "1" },
        "PRO Redis failure check"
    );
});
