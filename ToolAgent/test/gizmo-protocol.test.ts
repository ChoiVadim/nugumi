import assert from "node:assert/strict";
import { test } from "node:test";
import {
  parseGizmoManifestV2, validateGizmoManifestV2, validateGizmoValueV2,
  validateGizmoInputBindingV2, validateGizmoArtifactV2,
} from "../dist/gizmo-protocol.js";

const fixture = () => ({
  schemaVersion: 2, id: "user.explain", revision: "r1", name: "Explain", origin: "user",
  operations: [{ id: "run", inputs: [{ name: "text", type: "text" }], outputs: [{ name: "answer", type: "markdown" }],
    execution: { runtime: "prompt", instruction: "Explain the supplied text." } }],
  views: [{ id: "result", component: "markdown", bindings: { content: { source: "output", operation: "run", name: "answer" } } }],
});

test("manifest parses defaults and preserves nested JSON without coercion", () => {
  const source = { ...fixture(), state: { defaultValue: { count: 2.5, flags: [true, false, null], item: { id: "a" } } } };
  const parsed = parseGizmoManifestV2(source);
  assert.equal(parsed.experience, "tool");
  assert.equal(parsed.operations[0]?.inputs?.[0]?.required, true);
  assert.deepEqual(parsed.state?.defaultValue, { count: 2.5, flags: [true, false, null], item: { id: "a" } });
  assert.deepEqual(parseGizmoManifestV2(JSON.parse(JSON.stringify(parsed))), parsed);
});

test("unknown version, fields, null optionals, and missing fields fail closed", () => {
  assert.throws(() => validateGizmoManifestV2({ ...fixture(), schemaVersion: 3 }));
  assert.throws(() => validateGizmoManifestV2({ ...fixture(), executable: "sh" }));
  assert.throws(() => validateGizmoManifestV2({ ...fixture(), icon: null }));
  assert.throws(() => validateGizmoManifestV2({ ...fixture(), schemaVersion: undefined }));
});

test("unsafe package entries and contradictory executors are rejected", () => {
  for (const entry of ["../main.py", "/main.py", "scripts/../../main.py", "scripts\\main.py", "scripts//main.py", "scripts/%2e%2e/main.py"]) {
    assert.throws(() => validateGizmoManifestV2({ ...fixture(), operations: [{ id: "run", execution: { runtime: "python", entry } }] }), entry);
  }
  for (const runtime of ["python", "prompt", "agent", "native"]) {
    assert.throws(() => validateGizmoManifestV2({ ...fixture(), views: [], operations: [{ id: "run", execution: { runtime } }] }));
  }
  assert.throws(() => validateGizmoManifestV2({ ...fixture(), views: [], operations: [{ id: "run", execution: { runtime: "prompt", instruction: "Explain", capability: "capture" } }] }));
  validateGizmoManifestV2({ ...fixture(), views: [], operations: [{ id: "run", execution: { runtime: "python", entry: "scripts/main.py" } }] });
});

test("view references, lifecycle operations, and native capabilities must exist", () => {
  const source = fixture();
  source.views[0]!.bindings.content.name = "missing";
  assert.throws(() => validateGizmoManifestV2(source));
  assert.throws(() => validateGizmoManifestV2({ ...fixture(), lifecycle: { onMount: "missing" } }));
  assert.throws(() => validateGizmoManifestV2({ ...fixture(), views: [], operations: [{ id: "run", execution: { runtime: "native", capability: "capture" } }] }));
  validateGizmoManifestV2({ ...fixture(), views: [], capabilities: ["capture"], operations: [{ id: "run", execution: { runtime: "native", capability: "capture" } }] });
});

test("record schemas check nested values and reject unsupported keywords", () => {
  const schema = { type: "object", properties: { count: { type: "number" }, flags: { type: "array", items: { type: "boolean" } } }, required: ["count"], additionalProperties: false };
  validateGizmoValueV2({ count: 3, flags: [true] }, "record", false, schema);
  assert.throws(() => validateGizmoValueV2({ count: "3" }, "record", false, schema));
  assert.throws(() => validateGizmoValueV2({ count: 3, extra: false }, "record", false, schema));
  assert.throws(() => validateGizmoValueV2({ count: 3 }, "record", false, { ...schema, $ref: "remote.schema" }));
  assert.throws(() => validateGizmoValueV2("ok", "text", false, { type: "string", maxLength: -1 }));
});

test("collections and tables keep stable IDs and validate each typed item", () => {
  const table = { columns: [{ name: "size", type: "number" }], rows: [{ id: "row-1", values: { size: 12 } }] };
  validateGizmoValueV2(table, "table");
  validateGizmoValueV2([{ id: "item-1", type: "table", value: table }], "collection");
  assert.throws(() => validateGizmoValueV2([{ id: "item-1", type: "number", value: "12" }], "collection"));
  assert.throws(() => validateGizmoValueV2([{ id: "same", type: "text", value: "a" }, { id: "same", type: "text", value: "b" }], "collection"));
  assert.throws(() => validateGizmoValueV2({ ...table, rows: [{ id: "row-1", values: { size: "12" } }] }, "table"));
});

test("files keep source paths while mismatched media and text paths fail", () => {
  const file = { path: "/tmp/run-a/image.png", mediaType: "image/png" };
  validateGizmoValueV2(file, "image");
  assert.equal(file.path, "/tmp/run-a/image.png");
  assert.throws(() => validateGizmoValueV2("/tmp/image.png", "image"));
  assert.throws(() => validateGizmoValueV2({ ...file, mediaType: "audio/wav" }, "image"));
});

test("bindings distinguish explicit null from missing data and cannot mix variants", () => {
  validateGizmoInputBindingV2({ kind: "inline", value: null });
  validateGizmoInputBindingV2({ kind: "artifact", artifact: { id: "a1", revision: "r1", path: ["rows", "0"] } });
  assert.throws(() => validateGizmoInputBindingV2({ kind: "inline" }));
  assert.throws(() => validateGizmoInputBindingV2({ kind: "artifact", value: 1, artifact: { id: "a1" } }));
});

test("typed input bindings reject incompatible inline values and leave artifact resolution to the host", () => {
  const port = { name: "count", type: "number" as const };
  validateGizmoInputBindingV2({ kind: "inline", value: 12 }, port);
  assert.throws(() => validateGizmoInputBindingV2({ kind: "inline", value: "twelve" }, port));
  const multiple = { name: "counts", type: "number" as const, multiple: true, schema: { minimum: 0 } };
  validateGizmoInputBindingV2({ kind: "inline", value: [0, 12] }, multiple);
  assert.throws(() => validateGizmoInputBindingV2({ kind: "inline", value: 12 }, multiple));
  assert.throws(() => validateGizmoInputBindingV2({ kind: "inline", value: [-1] }, multiple));
  validateGizmoInputBindingV2({ kind: "artifact", artifact: { id: "artifact-1", revision: "r1" } }, port);
});

test("acquisition providers preserve fallback order and reject duplicate or empty names", () => {
  const source = fixture();
  const manifest = { ...source, operations: [{ ...source.operations[0], inputs: [{ name: "text", type: "text", acquisition: ["selection", "ask"] }] }] };
  const parsed = parseGizmoManifestV2(manifest);
  assert.deepEqual(parsed.operations[0]?.inputs?.[0]?.acquisition, ["selection", "ask"]);
  assert.deepEqual(parseGizmoManifestV2(JSON.parse(JSON.stringify(parsed))).operations[0]?.inputs?.[0]?.acquisition, ["selection", "ask"]);
  assert.deepEqual(parseGizmoManifestV2(source).operations[0]?.inputs?.[0]?.acquisition, []);
  for (const providers of [["selection", "selection"], ["selection", " "]]) {
    assert.throws(() => validateGizmoManifestV2({ ...manifest, operations: [{ ...source.operations[0], inputs: [{ name: "text", type: "text", acquisition: providers }] }] }));
  }
});

test("artifacts validate producer and typed payload", () => {
  const artifact = { id: "a1", type: "number", value: 12, producer: { runID: "run1", gizmoID: "g1", gizmoRevision: "r1", outputName: "size" } };
  validateGizmoArtifactV2(artifact);
  assert.throws(() => validateGizmoArtifactV2({ ...artifact, value: "12" }));
});

test("nonfinite, deep, oversized, and non-JSON values fail", () => {
  for (const value of [NaN, Infinity, undefined, new Date(), new Uint8Array(2)]) assert.throws(() => validateGizmoValueV2(value));
  assert.throws(() => validateGizmoValueV2("a".repeat(1_048_577), "text"));
  let deep: unknown = null;
  for (let index = 0; index < 34; index++) deep = [deep];
  assert.throws(() => validateGizmoValueV2(deep));
  // @ts-expect-error External JavaScript callers can supply an unknown type tag.
  assert.throws(() => validateGizmoValueV2("hello", "unsupported"));
});

test("a primitive output binding cannot read a nonexistent field", () => {
  const source = fixture();
  const manifest = { ...source, views: [{ id: "result", component: "markdown", bindings: { content: { source: "output", operation: "run", name: "answer", path: ["missing"] } } }] };
  assert.throws(() => validateGizmoManifestV2(manifest));
});
