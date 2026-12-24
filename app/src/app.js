const express = require("express");
const db = require("./db");
const {
    client: redis,
    connectRedis,
    disconnectRedis
} = require("./cache");
const authRoutes = require("./routes/auth");
const videoRoutes = require("./routes/videos");
const streamRoutes = require("./routes/stream");
const session = require("express-session");
const { RedisStore } = require("connect-redis");
const requireAuth = require("./middleware/requireAuth");
const adminRoutes = require("./routes/admin");
const path = require("path");
const seedDemoUsers = require("./scripts/seedDemoUsers");


const app = express();
const os = require("os");
const INSTANCE_ID = os.hostname();
app.get("/instance", (req, res) => {
    res.json({
        instance: INSTANCE_ID
    });
});

const PORT = 3000;

app.use(express.json());


const sessionOptions = {
    name: "streamforge.sid",
    secret: process.env.SESSION_SECRET,
    resave: false,
    saveUninitialized: false,
    cookie: {
        httpOnly: true,
        sameSite: "lax",
        secure: process.env.COOKIE_SECURE === "true",
        maxAge: 8 * 60 * 60 * 1000
    }
};

if (!sessionOptions.secret) {
    throw new Error("Falta configurar SESSION_SECRET");
}

if (process.env.REDIS_HOST) {
    sessionOptions.store = new RedisStore({
        client: redis,
        prefix: "streamforge:sess:"
    });
}

const redisSessionMiddleware = session(sessionOptions);
const memorySessionMiddleware = session({
    ...sessionOptions,
    store: undefined
});

app.get("/live", (req, res) => {
    res.status(200).json({ status: "ok" });
});

async function checkDatabase() {
    try {
        await db.query("SELECT 1");
        return true;
    } catch (error) {
        console.error("Health check MySQL:", error.message);
        return false;
    }
}

async function checkRedis() {
    if (!process.env.REDIS_HOST) return "disabled";

    try {
        if (await connectRedis() && redis.isReady) {
            await redis.ping();
            return "connected";
        }
    } catch (error) {
        console.error("Health check Redis:", error.message);
    }

    return "disconnected";
}

app.get("/ready", async (req, res) => {
    const databaseReady = await checkDatabase();
    res.status(databaseReady ? 200 : 503).json({
        status: databaseReady ? "ok" : "error",
        database: databaseReady ? "connected" : "disconnected"
    });
});

app.get("/health", async (req, res) => {
    let database = "disconnected";
    if (await checkDatabase()) database = "connected";
    const cache = await checkRedis();

    const allHealthy =
        database === "connected" &&
        (!process.env.REDIS_HOST || cache === "connected");

    res.status(allHealthy ? 200 : 503).json({
        status: allHealthy ? "ok" : "error",
        database,
        cache
    });
});

app.use(async (req, res, next) => {
    if (!process.env.REDIS_HOST) {
        return memorySessionMiddleware(req, res, next);
    }

    const redisAvailable = await connectRedis();
    if (!redisAvailable || !redis.isReady) {
        return memorySessionMiddleware(req, res, next);
    }

    return redisSessionMiddleware(req, res, next);
});


app.get("/player.html", (req, res) => {
    if (!req.session || !req.session.user) {
        return res.redirect("/login.html");
    }

    res.sendFile(path.join(__dirname, "../public/player.html"));
});

const requireAdmin = require("./middleware/requireAdmin");

app.get("/admin.html", (req, res, next) => {
    requireAdmin(req, res, (error) => {
        if (error) return next(error);

        res.sendFile(
            path.join(__dirname, "../public/admin.html")
        );
    });
});


app.use(express.static(path.join(__dirname, "../public")));



app.get("/", (req, res) => {
    res.send("StreamForge is running!");
});

app.get("/services", async (req, res) => {
    try {
        let redisAvailable = false;
        if (process.env.REDIS_HOST) {
            redisAvailable = await connectRedis();

            if (redisAvailable && redis.isReady) {
                const cachedServices = await redis.get("services");

                if (cachedServices) {
                    return res.json({
                        source: "redis",
                        data: JSON.parse(cachedServices)
                    });
                }
            }
        }

        const [rows] = await db.query(
            "SELECT id, name, status FROM services"
        );

        if (redisAvailable && redis.isReady) {
            await redis.setEx("services", 60, JSON.stringify(rows));
        }

        res.json({
            source: "mysql",
            data: rows
        });

    } catch (error) {
        console.error(error);

        res.status(500).json({
            status: "error"
        });
    }
});

app.use("/auth", authRoutes);
app.use("/api/videos", videoRoutes);
app.use("/video/stream", requireAuth, streamRoutes);
app.use("/api/admin", adminRoutes);

let server;
let shuttingDown = false;

function closeHttpServer() {
    if (!server) return Promise.resolve();

    return new Promise(resolve => {
        let settled = false;
        const finish = () => {
            if (settled) return;
            settled = true;
            resolve();
        };

        server.close(finish);
        setTimeout(() => {
            if (typeof server.closeAllConnections === "function") {
                server.closeAllConnections();
            }
            finish();
        }, 10000);
    });
}

function withTimeout(promise, timeout) {
    return Promise.race([
        promise,
        new Promise(resolve => setTimeout(resolve, timeout))
    ]);
}

async function shutdown(signal) {
    if (shuttingDown) return;
    shuttingDown = true;
    console.log(`Recibida ${signal}; cerrando StreamForge...`);

    await Promise.allSettled([
        closeHttpServer(),
        withTimeout(disconnectRedis(), 5000),
        withTimeout(db.end(), 5000)
    ]);

    process.exit(0);
}

process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));


async function startServer() {
    const maxRetries = 30;
    const retryDelay = 2000;

    for (let attempt = 1; attempt <= maxRetries; attempt++) {
        if (shuttingDown) return;

        try {
            await db.query("SELECT 1");
            console.log("MySQL conectado correctamente");
            break;
        } catch (error) {
            console.log(`MySQL no está listo (intento ${attempt}/${maxRetries})`);

            if (attempt === maxRetries) {
                console.error("No se pudo conectar a MySQL:", error.message);
                process.exit(1);
            }

            await new Promise(resolve => setTimeout(resolve, retryDelay));
        }
    }

    try {
        if (shuttingDown) return;
        await seedDemoUsers();

        server = app.listen(PORT, () => {
            console.log(`StreamForge listening on port ${PORT}`);
        });
    } catch (error) {
        console.error("No se pudo inicializar StreamForge:", error);
        process.exit(1);
    }
}

startServer();
