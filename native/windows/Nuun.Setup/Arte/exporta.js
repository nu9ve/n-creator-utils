// Saca el arte de tablero.html por capas a ../Assets/<estilo>, con el Edge de Windows sin ventana:
//   bun native/windows/Nuun.Setup/Arte/exporta.js
import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, mkdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

const edge = "C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe", page = pathToFileURL(join(import.meta.dir, "tablero.html")).href;
for (const [style, folder] of [["m", "moderno"], ["c", "cartel"]]) {
  const profile = mkdtempSync(join(tmpdir(), "nuun-arte-"));
  try {
    const { stdout } = spawnSync(edge, ["--headless=new", "--disable-gpu", "--no-first-run", `--user-data-dir=${profile}`, "--dump-dom", `${page}?exporta&s=${style}&dpr=2`], { maxBuffer: 1 << 28, timeout: 60000 });
    const body = `${stdout}`, layers = JSON.parse(body.slice(body.indexOf('{"'), body.lastIndexOf("}") + 1)), out = join(import.meta.dir, "..", "Assets", folder);
    mkdirSync(out, { recursive: true });
    for (const [name, url] of Object.entries(layers)) { const bytes = Buffer.from(url.slice(url.indexOf(",") + 1), "base64"); writeFileSync(join(out, name), bytes); console.log(folder, name, bytes.length); }
  } finally { rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); }
}
