// Maintainer only. See RELEASE.md. Needs homebrew-tap checked out beside this repository.
import assert from "node:assert/strict";
import { copyFileSync, cpSync, mkdirSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { join } from "node:path";
import { json, release, run, save, sha, text, unpack } from "../../homebrew-tap/scripts/mac-release.mjs";

process.chdir(fileURLToPath(new URL("../", import.meta.url)));
const manifest = "npm/package.json";
const installer = "bin/prepay-bar.js";
const dmg = version => `Prepay-Bar-${version}.dmg`;

await release({
  name: "prepay-bar", title: "Prepay Bar", pkg: "prepay-bar", branch: "main", output: "dist",
  generated: [manifest],
  assets: version => [dmg(version), "Prepay-Bar.dmg"],

  validate(version) {
    assert.equal(json(manifest).version, version);
  },

  test() {
    const result = text("swift", "test");
    assert.match(result, /Test run with [1-9]\d* tests? .*passed/);
    console.log(result.split("\n").at(-1));
    run("node", "--check", `npm/${installer}`);
  },

  build({ dir, version, dry }) {
    run("env", `NOTARIZE=${dry ? 0 : 1}`, "scripts/build-dmg.sh", dir);
    const file = join(dir, dmg(version));
    copyFileSync(file, join(dir, "Prepay-Bar.dmg"));
    const pkg = json(manifest);
    pkg.prepayBar.sha256 = sha(readFileSync(file));
    const stage = join(dir, "npm");
    mkdirSync(stage);
    cpSync("npm/bin", join(stage, "bin"), { recursive: true });
    copyFileSync("npm/README.md", join(stage, "README.md"));
    copyFileSync("LICENSE", join(stage, "LICENSE"));
    save(join(stage, "package.json"), pkg);
    run("npm", "pack", stage, "--ignore-scripts", "--pack-destination", dir, "--silent");
    if (!dry) save(manifest, pkg);
  },

  checkPackage(file, version, digest) {
    const files = text("tar", "-tzf", file).split("\n").sort();
    assert.deepEqual(files, ["LICENSE", "README.md", installer, "package.json"].map(f => `package/${f}`).sort());
    const pkg = JSON.parse(unpack(file, "package.json"));
    assert.equal(pkg.name, "prepay-bar");
    assert.equal(pkg.version, version);
    assert.equal(pkg.prepayBar.sha256, digest);
    assert.equal(pkg.scripts.postinstall, `node ${installer} postinstall`);
    assert.equal(sha(unpack(file, installer)), sha(readFileSync(`npm/${installer}`)), "Installer mismatch");
  },
});
