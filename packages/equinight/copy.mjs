// The package ships the same engine file the site and the tests use. Not published itself.
import { copyFileSync } from "node:fs"; const at = (p) => new URL(p, import.meta.url); copyFileSync(at("../../engine/replay.mjs"), at("engine.mjs")); copyFileSync(at("../../LICENSE"), at("LICENSE"));
