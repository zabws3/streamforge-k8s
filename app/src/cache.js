const { createClient } = require("redis");

const client = createClient({
    socket: {
        host: process.env.REDIS_HOST,
        port: process.env.REDIS_PORT
    }
});

const REDIS_RETRY_DELAY = 5000;
let lastConnectionAttempt = 0;
let connectionPromise;

client.on("error", (error) => {
    console.error("Redis error:", error);
});

async function connectRedis() {
    if (!process.env.REDIS_HOST) return false;
    if (client.isReady) return true;
    if (connectionPromise) return connectionPromise;

    const now = Date.now();
    if (now - lastConnectionAttempt < REDIS_RETRY_DELAY) return false;

    lastConnectionAttempt = now;
    connectionPromise = Promise.resolve()
        .then(() => client.connect())
        .then(() => true)
        .catch(error => {
            console.error("Redis connection failed:", error.message);
            return false;
        })
        .finally(() => {
            connectionPromise = undefined;
        });

    return connectionPromise;
}

async function disconnectRedis() {
    if (!client.isOpen) return;
    await client.quit();
}

async function invalidateVideoCache() {
    if (!process.env.REDIS_HOST) return;

    try {
        await connectRedis();

        for await (const batch of client.scanIterator({
            MATCH: "videos:*",
            COUNT: 100
        })) {
            const keys = Array.isArray(batch) ? batch : [batch];
            if (keys.length > 0) {
                await client.del(keys);
            }
        }
    } catch (error) {
        console.error("Could not invalidate video cache:", error);
    }
}

module.exports = {
    client,
    connectRedis,
    disconnectRedis,
    invalidateVideoCache
};
