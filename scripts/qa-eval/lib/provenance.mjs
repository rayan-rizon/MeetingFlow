import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { RUBRIC } from "./judge.mjs";

export const sha256 = (value) => createHash("sha256").update(value).digest("hex");
function sourceDigest(root, paths) {
  const hash = createHash("sha256");
  function visit(path) {
    if (statSync(path).isDirectory()) {
      for (const name of readdirSync(path).sort()) visit(join(path, name));
    } else { hash.update(relative(root, path)); hash.update(readFileSync(path)); }
  }
  for (const path of paths) visit(join(root, path));
  return hash.digest("hex");
}

export function provenance(root, built, model, judgeModel) {
  return {
    revision: execFileSync("git", ["rev-parse", "HEAD"], { cwd: root, encoding: "utf8" }).trim(),
    dirtyPatchHash: sha256(execFileSync("git", ["diff", "HEAD", "--binary"], { cwd: root, maxBuffer: 64 * 1024 * 1024 })),
    coreSourceHash: sourceDigest(root, ["shared/crates/core/src", "shared/Cargo.lock"]),
    evaluatorHash: sourceDigest(root, ["scripts/qa-eval/lib", "scripts/qa-eval/run.mjs"]),
    datasetHash: sha256(JSON.stringify(built.map((b) => b.scenario))),
    promptHash: sha256(JSON.stringify(built.map((b) => [b.system, b.user, b.policy]))),
    modelConfigHash: sha256(JSON.stringify(model)), judgeConfigHash: sha256(JSON.stringify(judgeModel)),
    judgeRubricHash: sha256(RUBRIC),
  };
}
