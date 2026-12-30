import { existsSync, readFileSync } from "node:fs";
import { cert, getApps, initializeApp, type App, type ServiceAccount } from "firebase-admin/app";
import { getAuth, type Auth } from "firebase-admin/auth";
import { getFirestore, type Firestore } from "firebase-admin/firestore";

function parseServiceAccountFromEnv(): ServiceAccount | null {
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT_JSON?.trim();
  if (raw) {
    const candidates = [raw];
    if (!raw.startsWith("{")) {
      try {
        candidates.push(Buffer.from(raw, "base64").toString("utf8"));
      } catch {
        // Ignore invalid base64 fallback.
      }
    }
    for (const candidate of candidates) {
      try {
        const parsed = JSON.parse(candidate) as Record<string, unknown>;
        const projectId =
          typeof parsed.project_id === "string"
            ? parsed.project_id
            : typeof parsed.projectId === "string"
              ? parsed.projectId
              : "";
        const clientEmail =
          typeof parsed.client_email === "string"
            ? parsed.client_email
            : typeof parsed.clientEmail === "string"
              ? parsed.clientEmail
              : "";
        const privateKeyRaw =
          typeof parsed.private_key === "string"
            ? parsed.private_key
            : typeof parsed.privateKey === "string"
              ? parsed.privateKey
              : "";
        if (projectId && clientEmail && privateKeyRaw) {
          return {
            projectId,
            clientEmail,
            privateKey: privateKeyRaw.replace(/\\n/g, "\n"),
          };
        }
      } catch {
        // Try next format.
      }
    }
    throw new Error(
      "FIREBASE_SERVICE_ACCOUNT_JSON is present but could not be parsed as a valid Firebase service account JSON or base64 payload.",
    );
  }

  const projectId = process.env.FIREBASE_PROJECT_ID?.trim();
  const clientEmail = process.env.FIREBASE_CLIENT_EMAIL?.trim();
  const privateKey = process.env.FIREBASE_PRIVATE_KEY?.trim();
  if (projectId && clientEmail && privateKey) {
    return {
      projectId,
      clientEmail,
      privateKey: privateKey.replace(/\\n/g, "\n"),
    };
  }

  const credsPath = process.env.GOOGLE_APPLICATION_CREDENTIALS?.trim();
  if (credsPath && existsSync(credsPath)) {
    let fileJson: Record<string, unknown>;
    try {
      fileJson = JSON.parse(readFileSync(credsPath, "utf8")) as Record<string, unknown>;
    } catch {
      throw new Error(
        "GOOGLE_APPLICATION_CREDENTIALS file could not be read or parsed as valid JSON.",
      );
    }
    const saProjectId =
      typeof fileJson.project_id === "string" ? fileJson.project_id.trim() : "";
    const saClientEmail =
      typeof fileJson.client_email === "string" ? fileJson.client_email.trim() : "";
    const saPrivateKey =
      typeof fileJson.private_key === "string" ? fileJson.private_key.trim() : "";
    if (!saProjectId || !saClientEmail || !saPrivateKey) {
      throw new Error(
        "GOOGLE_APPLICATION_CREDENTIALS file is missing required non-empty project_id, client_email, or private_key fields.",
      );
    }
    return {
      projectId: saProjectId,
      clientEmail: saClientEmail,
      privateKey: saPrivateKey.replace(/\\n/g, "\n"),
    };
  }

  return null;
}

type FirebaseAdminServices = { app: App; auth: Auth; db: Firestore };
let firebaseAdminOverride: FirebaseAdminServices | null = null;

/** Test-only: inject fake Admin services (pass null to restore the real SDK). */
export function setFirebaseAdminForTest(override: FirebaseAdminServices | null): void {
  firebaseAdminOverride = override;
}

export function getFirebaseAdmin(): FirebaseAdminServices {
  if (firebaseAdminOverride) return firebaseAdminOverride;
  let app = getApps()[0];
  if (!app) {
    const serviceAccount = parseServiceAccountFromEnv();
    if (serviceAccount) {
      app = initializeApp({
        credential: cert(serviceAccount),
        projectId: serviceAccount.projectId,
      });
    } else if (process.env.FIRESTORE_EMULATOR_HOST || process.env.FIREBASE_AUTH_EMULATOR_HOST) {
      app = initializeApp({
        projectId: process.env.FIREBASE_PROJECT_ID || process.env.GCLOUD_PROJECT || "demo-1wallet-rules",
      });
    } else {
      throw new Error(
        "Missing Firebase Admin credentials. Set FIREBASE_SERVICE_ACCOUNT_JSON (or FIREBASE_PROJECT_ID + FIREBASE_CLIENT_EMAIL + FIREBASE_PRIVATE_KEY) in environment variables.",
      );
    }
  }
  return {
    app,
    auth: getAuth(app),
    db: getFirestore(app),
  };
}

export function isFirebaseConfigured(): boolean {
  try {
    return (
      parseServiceAccountFromEnv() !== null ||
      Boolean(process.env.FIRESTORE_EMULATOR_HOST)
    );
  } catch {
    return false;
  }
}
