import assert from "node:assert/strict";
import test from "node:test";
import { Build } from "./build.mjs";

test("windows defaults to the unpacked app target", () => {
  assert.deepEqual(new Build("windows", []).parse().targets, ["app"]);
  assert.deepEqual(new Build("windows", ["--release"]).parse().targets, ["app"]);
});

test("windows accepts explicit distribution targets", () => {
  assert.deepEqual(
    new Build("windows", ["--release", "--target", "installer"]).parse().targets,
    ["installer"],
  );
  assert.deepEqual(
    new Build("windows", ["--target", "zip", "--target", "installer"]).parse().targets,
    ["zip", "installer"],
  );
  assert.throws(
    () => new Build("windows", ["--target", "dmg"]).parse(),
    /unsupported windows package target 'dmg'/,
  );
});

test("macos defaults to the unpacked app target", () => {
  assert.deepEqual(new Build("macos", []).parse().targets, ["app"]);
  assert.deepEqual(new Build("macos", ["--release"]).parse().targets, ["app"]);
});
