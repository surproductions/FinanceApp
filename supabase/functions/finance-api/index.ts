import postgres from "postgres";
import { type AppConfig, createApp } from "./app.ts";

function required(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`Missing secret ${name}`);
  return value;
}

function config(): AppConfig {
  // Sandbox unless production is spelled out, so a missing setting cannot use up a real connection.
  const environment = Deno.env.get("PLAID_ENV") ?? "sandbox";
  if (environment !== "sandbox" && environment !== "production") {
    throw new Error("PLAID_ENV must be sandbox or production");
  }
  return {
    sql: postgres(required("SUPABASE_DB_URL"), { prepare: false, max: 4, idle_timeout: 20, onnotice: () => {} }),
    accessKey: required("APP_ACCESS_KEY"),
    encryptionKey: required("TOKEN_ENCRYPTION_KEY"),
    plaid: { clientId: required("PLAID_CLIENT_ID"), secret: required("PLAID_SECRET"), environment },
    redirectUri: Deno.env.get("PLAID_REDIRECT_URI") || undefined,
    itemLimit: Number(Deno.env.get("PLAID_ITEM_LIMIT")) || 10,
  };
}

let app: Promise<(request: Request) => Promise<Response>> | undefined;

Deno.serve(async (request) => {
  try {
    app ??= Promise.resolve().then(() => createApp(config()));
    return await (await app)(request);
  } catch (e) {
    app = undefined;
    // These messages name a missing setting and never contain its value.
    console.error("setup problem:", e instanceof Error ? e.message : "unknown");
    return Response.json({
      error: { code: "NOT_SET_UP", message: "The server is missing a setting. Check the function's secrets and logs." },
    }, { status: 503 });
  }
});
