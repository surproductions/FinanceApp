import postgres from "postgres";

/** A throwaway database with the real migration applied. Needs TEST_DATABASE_URL. */
export async function freshDatabase() {
  const url = Deno.env.get("TEST_DATABASE_URL");
  if (!url) throw new Error("Set TEST_DATABASE_URL to a local Postgres");
  if (!["localhost", "127.0.0.1"].includes(new URL(url).hostname)) throw new Error("Tests only run on a local database");
  const name = "glide_" + crypto.randomUUID().replaceAll("-", "").slice(0, 12);
  const admin = postgres(url, { max: 1, onnotice: () => {} });
  await admin.unsafe(`do $$ begin create role anon; exception when duplicate_object then null; end $$;
    do $$ begin create role authenticated; exception when duplicate_object then null; end $$;`);
  await admin.unsafe(`create database ${name}`);
  const target = new URL(url);
  target.pathname = "/" + name;
  const sql = postgres(target.href, { prepare: false, max: 4, onnotice: () => {} });
  const folder = new URL("../../migrations/", import.meta.url);
  for (const file of [...Deno.readDirSync(folder)].map((f) => f.name).sort()) {
    await sql.unsafe(await Deno.readTextFile(new URL(file, folder)));
  }
  return {
    sql,
    async close() {
      await sql.end();
      await admin.unsafe(`drop database ${name}`);
      await admin.end();
    },
  };
}
