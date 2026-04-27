// functions/index.js
const functions = require("firebase-functions/v1");
const admin = require("firebase-admin");

admin.initializeApp();

const db = admin.firestore();

function send(res, code, body) {
  return res.status(code).json(body);
}

function getBearerToken(req) {
  const auth = req.headers.authorization || "";
  if (!auth.startsWith("Bearer ")) return null;
  return auth.substring(7).trim();
}

async function verifySuperAdmin(req) {
  const token = getBearerToken(req);

  if (!token) {
    throw new functions.https.HttpsError(
      "unauthenticated",
      "Authorization Bearer token missing"
    );
  }

  const decoded = await admin.auth().verifyIdToken(token);
  const uid = decoded.uid;

  const userDoc = await db.collection("users").doc(uid).get();
  const role = (userDoc.data()?.role || "").toString();

  if (role !== "super_admin") {
    throw new functions.https.HttpsError(
      "permission-denied",
      "Only super_admin can manage users"
    );
  }

  return { uid, decoded };
}

function normalizeId(raw) {
  return String(raw || "").trim().toLowerCase();
}

function makeEmailFromId(id) {
  return `${id}@test.com`;
}

exports.api_createUser = functions
  .region("us-central1")
  .https.onRequest(async (req, res) => {
    try {
      if (req.method !== "POST") {
        return send(res, 405, { ok: false, error: "Method Not Allowed" });
      }

      await verifySuperAdmin(req);

      const id = normalizeId(req.body?.id);
      const password = String(req.body?.password || "");
      const role = String(req.body?.role || "staff").trim() || "staff";

      if (!id) {
        return send(res, 400, { ok: false, error: "id is required" });
      }

      if (password.length < 6) {
        return send(res, 400, {
          ok: false,
          error: "password must be at least 6 characters",
        });
      }

      if (!["staff", "admin", "super_admin"].includes(role)) {
        return send(res, 400, { ok: false, error: "invalid role" });
      }

      const email = makeEmailFromId(id);

      const existedByEmail = await admin
        .auth()
        .getUserByEmail(email)
        .then((u) => u)
        .catch(() => null);

      if (existedByEmail) {
        return send(res, 409, {
          ok: false,
          error: "email already exists",
          email,
        });
      }

      const dupSnap = await db
        .collection("users")
        .where("id", "==", id)
        .limit(1)
        .get();

      if (!dupSnap.empty) {
        return send(res, 409, {
          ok: false,
          error: "id already exists",
          id,
        });
      }

      const created = await admin.auth().createUser({
        email,
        password,
      });

      await db.collection("users").doc(created.uid).set(
        {
          id,
          email,
          role,
          plainPassword: password,
          createdAt: admin.firestore.FieldValue.serverTimestamp(),
          updatedAt: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );

      return send(res, 200, {
        ok: true,
        uid: created.uid,
        email,
        id,
        role,
      });
    } catch (e) {
      console.error("api_createUser error:", e);

      if (e instanceof functions.https.HttpsError) {
        const map = {
          unauthenticated: 401,
          "permission-denied": 403,
          "invalid-argument": 400,
        };

        return send(res, map[e.code] || 400, {
          ok: false,
          error: e.message,
          code: e.code,
        });
      }

      return send(res, 500, {
        ok: false,
        error: e?.message || String(e),
      });
    }
  });

exports.api_deleteUser = functions
  .region("us-central1")
  .https.onRequest(async (req, res) => {
    try {
      if (req.method !== "POST") {
        return send(res, 405, { ok: false, error: "Method Not Allowed" });
      }

      await verifySuperAdmin(req);

      const uid = String(req.body?.uid || "").trim();

      if (!uid) {
        return send(res, 400, { ok: false, error: "uid is required" });
      }

      await admin.auth().deleteUser(uid).catch((err) => {
        const msg = String(err?.message || "").toLowerCase();
        if (!msg.includes("no user record")) {
          throw err;
        }
      });

      await db.collection("users").doc(uid).delete().catch(() => null);

      return send(res, 200, {
        ok: true,
        uid,
      });
    } catch (e) {
      console.error("api_deleteUser error:", e);

      if (e instanceof functions.https.HttpsError) {
        const map = {
          unauthenticated: 401,
          "permission-denied": 403,
          "invalid-argument": 400,
        };

        return send(res, map[e.code] || 400, {
          ok: false,
          error: e.message,
          code: e.code,
        });
      }

      return send(res, 500, {
        ok: false,
        error: e?.message || String(e),
      });
    }
  });