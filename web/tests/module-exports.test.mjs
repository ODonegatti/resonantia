// Regressao: um `export { nome }` apontando para identificador inexistente gera
// "Uncaught SyntaxError: Export 'nome' is not defined in module" no navegador e
// aborta o Web Shell inteiro. `node --check` NAO detecta esse erro de linkagem,
// entao validamos estaticamente todos os modulos de /web/js aqui.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const JS_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "js");

function stripComments(src) {
  return src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:\\])\/\/.*$/gm, "$1");
}

function declaredIdentifiers(src) {
  const names = new Set();
  const declRe = /\b(?:async\s+)?(?:function\*?|const|let|var|class)\s+([A-Za-z_$][\w$]*)/g;
  for (const m of src.matchAll(declRe)) names.add(m[1]);
  for (const m of src.matchAll(/import\s*\{([^}]*)\}\s*from/g)) {
    for (const part of m[1].split(",")) {
      const local = part.trim().split(/\s+as\s+/).pop();
      if (local) names.add(local);
    }
  }
  for (const m of src.matchAll(/import\s+([A-Za-z_$][\w$]*)\s*(?:,|from)/g)) names.add(m[1]);
  for (const m of src.matchAll(/import\s*\*\s*as\s+([A-Za-z_$][\w$]*)/g)) names.add(m[1]);
  return names;
}

function exportListLocals(src) {
  const locals = [];
  // Apenas listas locais (`export { a, b as c };`), nao re-exports (`export { x } from "./y.js"`).
  for (const m of src.matchAll(/export\s*\{([^}]*)\}\s*(?!\s*from)/g)) {
    for (const part of m[1].split(",")) {
      const local = part.trim().split(/\s+as\s+/)[0];
      if (local) locals.push(local);
    }
  }
  return locals;
}

const modules = readdirSync(JS_DIR).filter((f) => f.endsWith(".js"));

test("todo nome em export { ... } esta declarado no proprio modulo", () => {
  assert.ok(modules.length > 0, "nenhum modulo encontrado em /web/js");
  const problems = [];
  for (const file of modules) {
    const src = stripComments(readFileSync(path.join(JS_DIR, file), "utf8"));
    const declared = declaredIdentifiers(src);
    for (const local of exportListLocals(src)) {
      if (!declared.has(local)) problems.push(`${file}: export '${local}' nao declarado`);
    }
  }
  assert.deepEqual(problems, []);
});

test("main.js exporta selectAndPlayCatalogTrack e alias legado selectAndPlayDemoTrack", () => {
  const src = readFileSync(path.join(JS_DIR, "main.js"), "utf8");
  assert.match(src, /async function selectAndPlayCatalogTrack\(/);
  assert.match(src, /selectAndPlayCatalogTrack as selectAndPlayDemoTrack/);
});
