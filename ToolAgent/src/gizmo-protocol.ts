// BEGIN GENERATED GIZMO V2 CONTRACT — DO NOT EDIT
// Source: Schemas/gizmo-v2.schema.json; regenerate with python3 Scripts/generate-gizmo-protocol.py.
export type GizmoValueV2 = string | number | boolean | null | GizmoValueV2[] | { [key: string]: GizmoValueV2 };
export const gizmoProtocolLimitsV2 = {"maxDocumentBytes":2097152,"maxDepth":32,"maxCollectionItems":10000,"maxStringBytes":1048576,"maxOperations":128,"maxPorts":128,"maxViews":256} as const;
export type GizmoOriginV2 = "bundled" | "user";
export type GizmoExperienceV2 = "tool" | "app";
export type GizmoRuntimeV2 = "prompt" | "python" | "agent" | "native";
export type GizmoDataTypeV2 = "text" | "markdown" | "number" | "boolean" | "image" | "audio" | "video" | "file" | "record" | "table" | "collection" | "annotations";
export type GizmoBindingKindV2 = "inline" | "artifact";
export type GizmoViewBindingSourceV2 = "input" | "output" | "state" | "item" | "constant" | "run";
export type GizmoControlKindV2 = "text" | "textarea" | "number" | "toggle" | "select" | "file" | "drop";
export type GizmoStatePersistenceV2 = "persistent" | "session";
export type GizmoRunStatusV2 = "queued" | "awaitingInput" | "running" | "succeeded" | "failed" | "cancelled";
export type GizmoArtifactStatusV2 = "partial" | "complete";
export interface GizmoManifestV2 {
  schemaVersion: 2;
  id: string;
  revision: string;
  name: string;
  summary?: string;
  icon?: string;
  origin: GizmoOriginV2;
  experience?: GizmoExperienceV2;
  operations: Array<GizmoOperationV2>;
  views?: Array<GizmoViewV2>;
  lifecycle?: GizmoLifecycleV2;
  state?: GizmoStateDefinitionV2;
  capabilities?: Array<string>;
}
export interface GizmoOperationV2 {
  id: string;
  name?: string;
  summary?: string;
  inputs?: Array<GizmoPortV2>;
  outputs?: Array<GizmoPortV2>;
  execution: GizmoExecutionV2;
  capabilities?: Array<string>;
}
export interface GizmoPortV2 {
  name: string;
  type: GizmoDataTypeV2;
  label?: string;
  required?: boolean;
  multiple?: boolean;
  schema?: GizmoValueV2;
  defaultValue?: GizmoValueV2;
  acquisition?: Array<string>;
}
export interface GizmoExecutionV2 {
  runtime: GizmoRuntimeV2;
  entry?: string;
  instruction?: string;
  capability?: string;
  config?: Record<string, GizmoValueV2>;
}
export interface GizmoViewV2 {
  id: string;
  component: string;
  bindings?: Record<string, GizmoViewBindingV2>;
  actions?: Array<GizmoActionV2>;
  controls?: Array<GizmoControlV2>;
  children?: Array<GizmoViewV2>;
  config?: Record<string, GizmoValueV2>;
}
export interface GizmoViewBindingV2 {
  source: GizmoViewBindingSourceV2;
  operation?: string;
  name?: string;
  path?: Array<string>;
  value?: GizmoValueV2;
}
export interface GizmoActionV2 {
  id: string;
  event: string;
  operation: string;
  inputs?: Record<string, GizmoViewBindingV2>;
  stateTarget?: Array<string>;
}
export interface GizmoControlV2 {
  id: string;
  kind: GizmoControlKindV2;
  label?: string;
  binding?: GizmoViewBindingV2;
  options?: Array<GizmoValueV2>;
  config?: Record<string, GizmoValueV2>;
}
export interface GizmoLifecycleV2 {
  onMount?: string;
  onUnmount?: string;
  onRefresh?: string;
  refreshIntervalSeconds?: number;
}
export interface GizmoStateDefinitionV2 {
  schema?: GizmoValueV2;
  defaultValue: GizmoValueV2;
  persistence?: GizmoStatePersistenceV2;
  version?: number;
}
export interface GizmoArtifactReferenceV2 {
  id: string;
  revision?: string;
  path?: Array<string>;
}
export interface GizmoInputBindingV2 {
  kind: GizmoBindingKindV2;
  value?: GizmoValueV2;
  artifact?: GizmoArtifactReferenceV2;
}
export interface GizmoArtifactProducerV2 {
  runID: string;
  gizmoID: string;
  gizmoRevision: string;
  outputName: string;
}
export interface GizmoArtifactV2 {
  id: string;
  revision?: string;
  type: GizmoDataTypeV2;
  value: GizmoValueV2;
  multiple?: boolean;
  schema?: GizmoValueV2;
  producer: GizmoArtifactProducerV2;
  derivedFrom?: Array<GizmoArtifactReferenceV2>;
  status?: GizmoArtifactStatusV2;
  createdAt?: string;
}
export interface GizmoRunV2 {
  id: string;
  gizmoID: string;
  gizmoRevision: string;
  operationID: string;
  status?: GizmoRunStatusV2;
  inputs?: Record<string, GizmoInputBindingV2>;
  outputs?: Record<string, GizmoArtifactReferenceV2>;
  parentRunID?: string;
  sessionID?: string;
  requestID?: string;
  error?: string;
  createdAt?: string;
  updatedAt?: string;
}
export interface GizmoFileValueV2 {
  path: string;
  mediaType?: string;
  name?: string;
  byteCount?: number;
}
export interface GizmoTableColumnV2 {
  name: string;
  type: GizmoDataTypeV2;
  label?: string;
}
export interface GizmoTableRowV2 {
  id: string;
  values: Record<string, GizmoValueV2>;
}
export interface GizmoTableValueV2 {
  columns: Array<GizmoTableColumnV2>;
  rows: Array<GizmoTableRowV2>;
}
export interface GizmoCollectionItemV2 {
  id: string;
  type: GizmoDataTypeV2;
  value: GizmoValueV2;
  label?: string;
}
export interface GizmoAnnotationV2 {
  id: string;
  kind: string;
  geometry: GizmoValueV2;
  label?: string;
  data?: GizmoValueV2;
}
// Embedded source drives strict wire-shape checking; cross references remain semantic checks below.
export const gizmoWireSchemaV2 = {"$schema":"https://json-schema.org/draft/2020-12/schema","$id":"https://gizmate.local/schemas/gizmo-v2.schema.json","title":"Gizmate V2 protocol","$ref":"#/$defs/GizmoManifestV2","description":"The shared wire contract. Runtime requirements, cross references, typed values and resource limits are validated by both language semantic validators. Data schemas support type, properties, required, additionalProperties, items, enum, minimum, maximum, minLength, maxLength, minItems, maxItems only. Unknown schema keywords are rejected.","x-limits":{"maxDocumentBytes":2097152,"maxDepth":32,"maxCollectionItems":10000,"maxStringBytes":1048576,"maxOperations":128,"maxPorts":128,"maxViews":256},"$defs":{"GizmoValueV2":{"description":"Untagged recursive JSON: string, finite number, boolean, null, array, or object. Limits apply before typed validation.","x-json-value":true},"GizmoOriginV2":{"type":"string","enum":["bundled","user"]},"GizmoExperienceV2":{"type":"string","enum":["tool","app"]},"GizmoRuntimeV2":{"type":"string","enum":["prompt","python","agent","native"]},"GizmoDataTypeV2":{"type":"string","enum":["text","markdown","number","boolean","image","audio","video","file","record","table","collection","annotations"]},"GizmoBindingKindV2":{"type":"string","enum":["inline","artifact"]},"GizmoViewBindingSourceV2":{"type":"string","enum":["input","output","state","item","constant","run"]},"GizmoControlKindV2":{"type":"string","enum":["text","textarea","number","toggle","select","file","drop"]},"GizmoStatePersistenceV2":{"type":"string","enum":["persistent","session"]},"GizmoRunStatusV2":{"type":"string","enum":["queued","awaitingInput","running","succeeded","failed","cancelled"]},"GizmoArtifactStatusV2":{"type":"string","enum":["partial","complete"]},"GizmoManifestV2":{"type":"object","additionalProperties":false,"properties":{"schemaVersion":{"type":"integer","const":2,"default":2},"id":{"type":"string"},"revision":{"type":"string"},"name":{"type":"string"},"summary":{"type":"string","default":""},"icon":{"type":"string"},"origin":{"$ref":"#/$defs/GizmoOriginV2"},"experience":{"$ref":"#/$defs/GizmoExperienceV2","default":"tool"},"operations":{"type":"array","items":{"$ref":"#/$defs/GizmoOperationV2"}},"views":{"type":"array","items":{"$ref":"#/$defs/GizmoViewV2"},"default":[]},"lifecycle":{"$ref":"#/$defs/GizmoLifecycleV2"},"state":{"$ref":"#/$defs/GizmoStateDefinitionV2"},"capabilities":{"type":"array","items":{"type":"string"},"default":[]}},"required":["schemaVersion","id","revision","name","origin","operations"]},"GizmoOperationV2":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"string"},"name":{"type":"string"},"summary":{"type":"string","default":""},"inputs":{"type":"array","items":{"$ref":"#/$defs/GizmoPortV2"},"default":[]},"outputs":{"type":"array","items":{"$ref":"#/$defs/GizmoPortV2"},"default":[]},"execution":{"$ref":"#/$defs/GizmoExecutionV2"},"capabilities":{"type":"array","items":{"type":"string"},"default":[]}},"required":["id","execution"]},"GizmoPortV2":{"type":"object","additionalProperties":false,"properties":{"name":{"type":"string"},"type":{"$ref":"#/$defs/GizmoDataTypeV2"},"label":{"type":"string"},"required":{"type":"boolean","default":true},"multiple":{"type":"boolean","default":false},"schema":{"$ref":"#/$defs/GizmoValueV2"},"defaultValue":{"$ref":"#/$defs/GizmoValueV2"},"acquisition":{"type":"array","items":{"type":"string"},"default":[]}},"required":["name","type"]},"GizmoExecutionV2":{"type":"object","additionalProperties":false,"properties":{"runtime":{"$ref":"#/$defs/GizmoRuntimeV2"},"entry":{"type":"string"},"instruction":{"type":"string"},"capability":{"type":"string"},"config":{"type":"object","additionalProperties":{"$ref":"#/$defs/GizmoValueV2"},"default":{}}},"required":["runtime"]},"GizmoViewV2":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"string"},"component":{"type":"string"},"bindings":{"type":"object","additionalProperties":{"$ref":"#/$defs/GizmoViewBindingV2"},"default":{}},"actions":{"type":"array","items":{"$ref":"#/$defs/GizmoActionV2"},"default":[]},"controls":{"type":"array","items":{"$ref":"#/$defs/GizmoControlV2"},"default":[]},"children":{"type":"array","items":{"$ref":"#/$defs/GizmoViewV2"},"default":[]},"config":{"type":"object","additionalProperties":{"$ref":"#/$defs/GizmoValueV2"},"default":{}}},"required":["id","component"]},"GizmoViewBindingV2":{"type":"object","additionalProperties":false,"properties":{"source":{"$ref":"#/$defs/GizmoViewBindingSourceV2"},"operation":{"type":"string"},"name":{"type":"string"},"path":{"type":"array","items":{"type":"string"},"default":[]},"value":{"$ref":"#/$defs/GizmoValueV2"}},"required":["source"]},"GizmoActionV2":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"string"},"event":{"type":"string"},"operation":{"type":"string"},"inputs":{"type":"object","additionalProperties":{"$ref":"#/$defs/GizmoViewBindingV2"},"default":{}},"stateTarget":{"type":"array","items":{"type":"string"}}},"required":["id","event","operation"]},"GizmoControlV2":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"string"},"kind":{"$ref":"#/$defs/GizmoControlKindV2"},"label":{"type":"string"},"binding":{"$ref":"#/$defs/GizmoViewBindingV2"},"options":{"type":"array","items":{"$ref":"#/$defs/GizmoValueV2"},"default":[]},"config":{"type":"object","additionalProperties":{"$ref":"#/$defs/GizmoValueV2"},"default":{}}},"required":["id","kind"]},"GizmoLifecycleV2":{"type":"object","additionalProperties":false,"properties":{"onMount":{"type":"string"},"onUnmount":{"type":"string"},"onRefresh":{"type":"string"},"refreshIntervalSeconds":{"type":"number"}},"required":[]},"GizmoStateDefinitionV2":{"type":"object","additionalProperties":false,"properties":{"schema":{"$ref":"#/$defs/GizmoValueV2"},"defaultValue":{"$ref":"#/$defs/GizmoValueV2"},"persistence":{"$ref":"#/$defs/GizmoStatePersistenceV2","default":"persistent"},"version":{"type":"integer","default":1}},"required":["defaultValue"]},"GizmoArtifactReferenceV2":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"string"},"revision":{"type":"string","default":"1"},"path":{"type":"array","items":{"type":"string"},"default":[]}},"required":["id"]},"GizmoInputBindingV2":{"type":"object","additionalProperties":false,"properties":{"kind":{"$ref":"#/$defs/GizmoBindingKindV2"},"value":{"$ref":"#/$defs/GizmoValueV2"},"artifact":{"$ref":"#/$defs/GizmoArtifactReferenceV2"}},"required":["kind"]},"GizmoArtifactProducerV2":{"type":"object","additionalProperties":false,"properties":{"runID":{"type":"string"},"gizmoID":{"type":"string"},"gizmoRevision":{"type":"string"},"outputName":{"type":"string"}},"required":["runID","gizmoID","gizmoRevision","outputName"]},"GizmoArtifactV2":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"string"},"revision":{"type":"string","default":"1"},"type":{"$ref":"#/$defs/GizmoDataTypeV2"},"value":{"$ref":"#/$defs/GizmoValueV2"},"multiple":{"type":"boolean","default":false},"schema":{"$ref":"#/$defs/GizmoValueV2"},"producer":{"$ref":"#/$defs/GizmoArtifactProducerV2"},"derivedFrom":{"type":"array","items":{"$ref":"#/$defs/GizmoArtifactReferenceV2"},"default":[]},"status":{"$ref":"#/$defs/GizmoArtifactStatusV2","default":"complete"},"createdAt":{"type":"string"}},"required":["id","type","value","producer"]},"GizmoRunV2":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"string"},"gizmoID":{"type":"string"},"gizmoRevision":{"type":"string"},"operationID":{"type":"string"},"status":{"$ref":"#/$defs/GizmoRunStatusV2","default":"queued"},"inputs":{"type":"object","additionalProperties":{"$ref":"#/$defs/GizmoInputBindingV2"},"default":{}},"outputs":{"type":"object","additionalProperties":{"$ref":"#/$defs/GizmoArtifactReferenceV2"},"default":{}},"parentRunID":{"type":"string"},"sessionID":{"type":"string"},"requestID":{"type":"string"},"error":{"type":"string"},"createdAt":{"type":"string"},"updatedAt":{"type":"string"}},"required":["id","gizmoID","gizmoRevision","operationID"]},"GizmoFileValueV2":{"type":"object","additionalProperties":false,"properties":{"path":{"type":"string"},"mediaType":{"type":"string"},"name":{"type":"string"},"byteCount":{"type":"integer"}},"required":["path"]},"GizmoTableColumnV2":{"type":"object","additionalProperties":false,"properties":{"name":{"type":"string"},"type":{"$ref":"#/$defs/GizmoDataTypeV2"},"label":{"type":"string"}},"required":["name","type"]},"GizmoTableRowV2":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"string"},"values":{"type":"object","additionalProperties":{"$ref":"#/$defs/GizmoValueV2"},"default":{}}},"required":["id","values"]},"GizmoTableValueV2":{"type":"object","additionalProperties":false,"properties":{"columns":{"type":"array","items":{"$ref":"#/$defs/GizmoTableColumnV2"}},"rows":{"type":"array","items":{"$ref":"#/$defs/GizmoTableRowV2"}}},"required":["columns","rows"]},"GizmoCollectionItemV2":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"string"},"type":{"$ref":"#/$defs/GizmoDataTypeV2"},"value":{"$ref":"#/$defs/GizmoValueV2"},"label":{"type":"string"}},"required":["id","type","value"]},"GizmoAnnotationV2":{"type":"object","additionalProperties":false,"properties":{"id":{"type":"string"},"kind":{"type":"string"},"geometry":{"$ref":"#/$defs/GizmoValueV2"},"label":{"type":"string"},"data":{"$ref":"#/$defs/GizmoValueV2"}},"required":["id","kind","geometry"]}}};
// END GENERATED GIZMO V2 CONTRACT

/** Semantic checks complement the generated strict wire schema above. No input is coerced. */
export class GizmoProtocolErrorV2 extends Error {
  readonly path: string;
  constructor(path: string, message: string) { super(`${path}: ${message}`); this.name = "GizmoProtocolErrorV2"; this.path = path; }
}

type WireSchema = {
  $ref?: string; type?: string; const?: unknown; enum?: unknown[];
  properties?: Record<string, WireSchema>; required?: string[];
  additionalProperties?: boolean | WireSchema; items?: WireSchema; default?: unknown;
  "x-json-value"?: boolean;
};
const definitions = gizmoWireSchemaV2.$defs as Record<string, WireSchema>;
const own = (object: object, key: string): boolean => Object.prototype.hasOwnProperty.call(object, key);
function fail(path: string, message: string): never { throw new GizmoProtocolErrorV2(path, message); }
const bytes = (value: string): number => new TextEncoder().encode(value).length;
function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value) &&
    (Object.getPrototypeOf(value) === Object.prototype || Object.getPrototypeOf(value) === null);
}
function object(value: unknown, path: string): Record<string, unknown> {
  if (!isObject(value)) fail(path, "Expected an object");
  return value;
}
function array(value: unknown, path: string): unknown[] {
  if (!Array.isArray(value)) fail(path, "Expected an array");
  return value;
}
function nonempty(value: string, path: string): void {
  if (!value.trim() || value.includes("\0")) fail(path, "Expected a nonempty string without NUL characters");
}
function identifier(value: string, path: string): void {
  if (!/^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/.test(value)) fail(path, "Expected a safe identifier of 1...128 characters");
}
function unique(values: string[], path: string): void {
  for (const value of values) nonempty(value, path);
  if (new Set(values).size !== values.length) fail(path, "Duplicate identifiers");
}
function bounds(value: unknown, path = "$", depth = 0): asserts value is GizmoValueV2 {
  if (depth > gizmoProtocolLimitsV2.maxDepth) fail(path, "JSON exceeds the maximum nesting depth");
  if (value === null || typeof value === "boolean") return;
  if (typeof value === "number") { if (!Number.isFinite(value)) fail(path, "Numbers must be finite"); return; }
  if (typeof value === "string") { if (bytes(value) > gizmoProtocolLimitsV2.maxStringBytes) fail(path, "String exceeds the maximum size"); return; }
  if (Array.isArray(value)) {
    if (value.length > gizmoProtocolLimitsV2.maxCollectionItems) fail(path, "Array has too many items");
    for (let index = 0; index < value.length; index++) bounds(value[index], `${path}[${index}]`, depth + 1);
    return;
  }
  if (isObject(value)) {
    const entries = Object.entries(value);
    if (entries.length > gizmoProtocolLimitsV2.maxCollectionItems || Object.getOwnPropertySymbols(value).length) fail(path, "Invalid JSON object");
    for (const [key, child] of entries) { bounds(key, path, depth + 1); bounds(child, `${path}.${key}`, depth + 1); }
    return;
  }
  fail(path, "Expected a JSON value");
}
function documentBounds(value: unknown): asserts value is GizmoValueV2 {
  bounds(value);
  if (bytes(JSON.stringify(value)) > gizmoProtocolLimitsV2.maxDocumentBytes) fail("$", "JSON exceeds the maximum document size");
}
function resolve(schema: WireSchema): WireSchema {
  if (!schema.$ref) return schema;
  return definitions[schema.$ref.split("/").at(-1)!] ?? fail("$", "Unknown generated schema reference");
}
function wire(value: unknown, inputSchema: WireSchema, path = "$"): void {
  const schema = resolve(inputSchema);
  if (schema["x-json-value"]) return; // Already checked by documentBounds.
  if (own(schema, "const") && value !== schema.const) fail(path, "Unsupported protocol version");
  if (schema.enum && !schema.enum.includes(value)) fail(path, "Unknown enum value");
  switch (schema.type) {
    case "string": if (typeof value !== "string") fail(path, "Expected a string"); break;
    case "number": if (typeof value !== "number") fail(path, "Expected a number"); break;
    case "integer": if (typeof value !== "number" || !Number.isSafeInteger(value)) fail(path, "Expected a safe integer"); break;
    case "boolean": if (typeof value !== "boolean") fail(path, "Expected a boolean"); break;
    case "array": for (const [index, child] of array(value, path).entries()) wire(child, schema.items!, `${path}[${index}]`); break;
    case "object": {
      const fields = object(value, path);
      for (const key of schema.required ?? []) if (!own(fields, key)) fail(path, `Missing required field ${key}`);
      for (const [key, child] of Object.entries(fields)) {
        if (schema.properties && own(schema.properties, key)) wire(child, schema.properties[key]!, `${path}.${key}`);
        else if (schema.additionalProperties === false) fail(path, `Unknown V2 field ${key}`);
        else if (typeof schema.additionalProperties === "object") wire(child, schema.additionalProperties, `${path}.${key}`);
      }
      break;
    }
    default: fail(path, "Unsupported generated wire schema");
  }
}
function checkWire(value: unknown, name: string): void { documentBounds(value); wire(value, definitions[name]!); }
function withDefaults(value: unknown, inputSchema: WireSchema): unknown {
  const schema = resolve(inputSchema);
  if (schema["x-json-value"]) return value;
  if (schema.type === "array") return (value as unknown[]).map(child => withDefaults(child, schema.items!));
  if (schema.type !== "object") return value;
  const output = Object.fromEntries(Object.entries(value as Record<string, unknown>).map(([key, child]) => {
    const childSchema = schema.properties?.[key] ?? (typeof schema.additionalProperties === "object" ? schema.additionalProperties : undefined);
    return [key, childSchema ? withDefaults(child, childSchema) : child];
  }));
  for (const [key, prop] of Object.entries(schema.properties ?? {})) {
    if (!own(output, key) && own(prop, "default")) output[key] = structuredClone(prop.default);
  }
  return output;
}

/** Parse a decoded JSON document, apply schema defaults, and validate references and data. */
export function parseGizmoManifestV2(value: unknown): GizmoManifestV2 {
  checkWire(value, "GizmoManifestV2");
  const parsed = withDefaults(structuredClone(value), definitions["GizmoManifestV2"]!);
  validateGizmoManifestV2(parsed);
  return parsed;
}

/** Validate raw JSON text before parsing to bound input bytes as well as decoded values. */
export function decodeGizmoManifestV2(json: string): GizmoManifestV2 {
  if (bytes(json) > gizmoProtocolLimitsV2.maxDocumentBytes) fail("$", "Manifest exceeds the maximum document size");
  return parseGizmoManifestV2(JSON.parse(json));
}

const schemaKeys = new Set(["type", "properties", "required", "additionalProperties", "items", "enum", "minimum", "maximum", "minLength", "maxLength", "minItems", "maxItems"]);
function dataSchema(schema: unknown, path: string): void {
  const fields = object(schema, path);
  for (const key of Object.keys(fields)) if (!schemaKeys.has(key)) fail(path, "Unsupported data-schema keyword");
  if (own(fields, "type") && !["object", "array", "string", "number", "integer", "boolean", "null"].includes(fields["type"] as string)) fail(path, "Unsupported schema type");
  if (own(fields, "properties")) for (const [key, child] of Object.entries(object(fields["properties"], path))) dataSchema(child, `${path}.properties.${key}`);
  if (own(fields, "required")) {
    const names = array(fields["required"], path);
    if (names.some(name => typeof name !== "string")) fail(path, "required must contain strings");
    unique(names as string[], `${path}.required`);
  }
  if (own(fields, "additionalProperties") && typeof fields["additionalProperties"] !== "boolean") dataSchema(fields["additionalProperties"], `${path}.additionalProperties`);
  if (own(fields, "items")) dataSchema(fields["items"], `${path}.items`);
  if (own(fields, "enum") && array(fields["enum"], path).length === 0) fail(path, "enum must be nonempty");
  for (const key of ["minimum", "maximum", "minLength", "maxLength", "minItems", "maxItems"]) {
    if (!own(fields, key)) continue;
    const value = fields[key];
    if (typeof value !== "number" || !Number.isFinite(value)) fail(path, `${key} must be a finite number`);
    if (key !== "minimum" && key !== "maximum" && (value < 0 || !Number.isInteger(value))) fail(path, `${key} must be a nonnegative integer`);
  }
  for (const [min, max] of [["minimum", "maximum"], ["minLength", "maxLength"], ["minItems", "maxItems"]] as const) {
    if (typeof fields[min] === "number" && typeof fields[max] === "number" && fields[min] > fields[max]) fail(path, "Schema minimum exceeds maximum");
  }
}
function equalJSON(a: unknown, b: unknown): boolean {
  if (a === b) return true;
  if (Array.isArray(a) && Array.isArray(b)) return a.length === b.length && a.every((value, index) => equalJSON(value, b[index]));
  if (isObject(a) && isObject(b)) return Object.keys(a).length === Object.keys(b).length && Object.keys(a).every(key => own(b, key) && equalJSON(a[key], b[key]));
  return false;
}
function dataValue(value: GizmoValueV2, schema: unknown, path: string): void {
  const fields = object(schema, path);
  if (own(fields, "type")) {
    const type = fields["type"];
    const matches = type === "null" ? value === null : type === "object" ? isObject(value) : type === "array" ? Array.isArray(value) :
      type === "integer" ? typeof value === "number" && Number.isInteger(value) : typeof value === type;
    if (!matches) fail(path, `Value does not match schema type ${String(type)}`);
  }
  if (own(fields, "enum") && !(fields["enum"] as unknown[]).some(choice => equalJSON(choice, value))) fail(path, "Value is outside the schema enum");
  const range = (number: number, min: string, max: string): void => {
    if (typeof fields[min] === "number" && number < fields[min]) fail(path, `Value is below ${min}`);
    if (typeof fields[max] === "number" && number > fields[max]) fail(path, `Value exceeds ${max}`);
  };
  if (isObject(value)) {
    const props = (fields["properties"] ?? {}) as Record<string, unknown>;
    for (const key of (fields["required"] ?? []) as string[]) if (!own(value, key)) fail(path, `Missing required field ${key}`);
    for (const [key, child] of Object.entries(value)) {
      if (own(props, key)) dataValue(child as GizmoValueV2, props[key], `${path}.${key}`);
      else if (fields["additionalProperties"] === false) fail(path, `Unexpected field ${key}`);
      else if (isObject(fields["additionalProperties"])) dataValue(child as GizmoValueV2, fields["additionalProperties"], `${path}.${key}`);
    }
  } else if (Array.isArray(value)) {
    range(value.length, "minItems", "maxItems");
    if (own(fields, "items")) value.forEach((child, index) => dataValue(child, fields["items"], `${path}[${index}]`));
  } else if (typeof value === "string") range(Array.from(value).length, "minLength", "maxLength");
  else if (typeof value === "number") range(value, "minimum", "maximum");
}

/** Validate untagged JSON and optionally the port's declared type/schema. Multiple means an array of that type. */
export function validateGizmoValueV2(value: unknown, type?: GizmoDataTypeV2, multiple = false, schema?: GizmoValueV2): asserts value is GizmoValueV2 {
  documentBounds(value);
  if (schema !== undefined) { documentBounds(schema); dataSchema(schema, "$.schema"); }
  const one = (item: GizmoValueV2, path: string): void => {
    if (type !== undefined) typedValue(item, type, path);
    if (schema !== undefined) dataValue(item, schema, path);
  };
  if (multiple) (array(value, "$") as GizmoValueV2[]).forEach((item, index) => one(item, `$[${index}]`));
  else one(value, "$");
}
function typedValue(value: GizmoValueV2, type: GizmoDataTypeV2, path: string): void {
  switch (type) {
    case "text": case "markdown": if (typeof value !== "string") fail(path, `Expected ${type} data`); break;
    case "number": if (typeof value !== "number") fail(path, "Expected number data"); break;
    case "boolean": if (typeof value !== "boolean") fail(path, "Expected boolean data"); break;
    case "record": object(value, path); break;
    case "image": case "audio": case "video": case "file": {
      wire(value, definitions["GizmoFileValueV2"]!, path);
      const file = value as unknown as GizmoFileValueV2;
      if (!file.path || file.path.includes("\0") || (file.byteCount ?? 0) < 0) fail(path, "A file requires a nonempty path and a nonnegative size");
      if (file.mediaType !== undefined && (!file.mediaType.includes("/") || /\s/.test(file.mediaType) || (type !== "file" && !file.mediaType.startsWith(type + "/")))) fail(path, "Media type does not match data type");
      break;
    }
    case "table": {
      wire(value, definitions["GizmoTableValueV2"]!, path);
      const table = value as unknown as GizmoTableValueV2;
      unique(table.columns.map(column => column.name), `${path}.columns`);
      unique(table.rows.map(row => row.id), `${path}.rows`);
      if (!table.columns.length) fail(path, "A table requires columns");
      for (const row of table.rows) {
        if (Object.keys(row.values).length !== table.columns.length || table.columns.some(column => !own(row.values, column.name))) fail(path, "Table rows must supply exactly the declared columns");
        for (const column of table.columns) typedValue(row.values[column.name]!, column.type, `${path}.rows.${row.id}.${column.name}`);
      }
      break;
    }
    case "collection": {
      const items = array(value, path);
      for (const item of items) wire(item, definitions["GizmoCollectionItemV2"]!, path);
      const typed = items as GizmoCollectionItemV2[];
      unique(typed.map(item => item.id), path);
      for (const item of typed) typedValue(item.value, item.type, `${path}.${item.id}.value`);
      break;
    }
    case "annotations": {
      const annotations = array(value, path);
      for (const annotation of annotations) wire(annotation, definitions["GizmoAnnotationV2"]!, path);
      const typed = annotations as GizmoAnnotationV2[];
      unique(typed.map(item => item.id), path);
      for (const annotation of typed) { nonempty(annotation.kind, path); object(annotation.geometry, path); }
      break;
    }
    default: fail(path, "Unknown data type");
  }
}

export function validateGizmoEntryPathV2(path: string): void {
  const parts = path.split("/");
  if (!path || bytes(path) > 1024 || /[\\%:\x00-\x1f\x7f-\x9f]/.test(path) || parts.some(part => !part || part === "." || part === ".." || part === "~")) fail("$.execution.entry", "Expected a safe relative package path");
}
function execution(value: GizmoExecutionV2): void {
  if (value.entry !== undefined) validateGizmoEntryPathV2(value.entry);
  if (value.instruction !== undefined) nonempty(value.instruction, "$.execution.instruction");
  if (value.capability !== undefined) nonempty(value.capability, "$.execution.capability");
  switch (value.runtime) {
    case "python": if (value.entry === undefined || value.instruction !== undefined || value.capability !== undefined) fail("$.execution", "Python requires only an entry path"); break;
    case "prompt": case "agent": if ((value.entry !== undefined) === (value.instruction !== undefined) || value.capability !== undefined) fail("$.execution", "Prompt/agent requires exactly one entry or instruction"); break;
    case "native": if (value.capability === undefined || value.entry !== undefined || value.instruction !== undefined) fail("$.execution", "Native execution requires only a capability"); break;
  }
}
function port(value: GizmoPortV2): void {
  identifier(value.name, "$.port.name");
  if (value.schema !== undefined) dataSchema(value.schema, "$.port.schema");
  if (value.defaultValue !== undefined) validateGizmoValueV2(value.defaultValue, value.type, value.multiple ?? false, value.schema);
  unique(value.acquisition ?? [], "$.port.acquisition");
}
function bindingPath(path: string[]): void {
  if (path.length > gizmoProtocolLimitsV2.maxDepth) fail("$.binding.path", "Binding path is too deep");
  for (const part of path) { nonempty(part, "$.binding.path"); if (part === "." || part === "..") fail("$.binding.path", "Binding path must use explicit field names or array indices"); }
}
function valueHasPath(value: unknown, path: string[]): boolean {
  if (!path.length) return true;
  const first = path[0]!;
  if (isObject(value) && own(value, first)) return valueHasPath(value[first], path.slice(1));
  if (Array.isArray(value) && arrayIndex(first) && Number(first) < value.length) return valueHasPath(value[Number(first)], path.slice(1));
  return false;
}
function schemaHasPath(schema: unknown, path: string[], multiple = false): boolean {
  if (!path.length) return true;
  const first = path[0]!;
  if (multiple) return arrayIndex(first) && schemaHasPath(schema, path.slice(1));
  if (!isObject(schema)) return false;
  const props = schema["properties"];
  if (isObject(props) && own(props, first)) return schemaHasPath(props[first], path.slice(1));
  if (own(schema, "items") && arrayIndex(first)) return schemaHasPath(schema["items"], path.slice(1));
  return false;
}
function arrayIndex(value: string): boolean { return /^\d+$/.test(value) && Number.isSafeInteger(Number(value)); }

export function validateGizmoManifestV2(value: unknown): asserts value is GizmoManifestV2 {
  checkWire(value, "GizmoManifestV2");
  const manifest = value as GizmoManifestV2;
  identifier(manifest.id, "$.id"); identifier(manifest.revision, "$.revision"); nonempty(manifest.name, "$.name");
  if (!manifest.operations.length || manifest.operations.length > gizmoProtocolLimitsV2.maxOperations) fail("$.operations", "Invalid operation count");
  unique(manifest.operations.map(operation => operation.id), "$.operations"); unique(manifest.capabilities ?? [], "$.capabilities");
  const operations = new Map(manifest.operations.map(operation => [operation.id, operation]));
  for (const operation of manifest.operations) {
    identifier(operation.id, "$.operation.id");
    const inputs = operation.inputs ?? []; const outputs = operation.outputs ?? [];
    if (inputs.length > gizmoProtocolLimitsV2.maxPorts || outputs.length > gizmoProtocolLimitsV2.maxPorts) fail("$.operation", "Too many ports");
    unique(inputs.map(input => input.name), "$.operation.inputs"); unique(outputs.map(output => output.name), "$.operation.outputs"); unique(operation.capabilities ?? [], "$.operation.capabilities");
    for (const value of [...inputs, ...outputs]) port(value);
    execution(operation.execution);
    if (operation.execution.capability !== undefined && ![...(manifest.capabilities ?? []), ...(operation.capabilities ?? [])].includes(operation.execution.capability)) fail("$.operation", "Native executor capability must be declared");
  }
  if (manifest.state) {
    if ((manifest.state.version ?? 1) <= 0 || !isObject(manifest.state.defaultValue)) fail("$.state", "State requires a positive version and an object default");
    if (manifest.state.schema !== undefined) { dataSchema(manifest.state.schema, "$.state.schema"); dataValue(manifest.state.defaultValue, manifest.state.schema, "$.state.defaultValue"); }
  }
  if (manifest.lifecycle) {
    const lifecycle = manifest.lifecycle;
    for (const id of [lifecycle.onMount, lifecycle.onUnmount, lifecycle.onRefresh]) if (id !== undefined && !operations.has(id)) fail("$.lifecycle", `Unknown lifecycle operation ${id}`);
    const interval = lifecycle.refreshIntervalSeconds;
    if (interval !== undefined && (interval < 1 || interval > 86_400 || lifecycle.onRefresh === undefined)) fail("$.lifecycle", "Refresh intervals require onRefresh and must be 1...86400 seconds");
  }
  const statePath = (path: string[]): void => {
    bindingPath(path);
    if (!manifest.state) fail("$.views.bindings", "State binding requires a state definition");
    if (path.length && !valueHasPath(manifest.state.defaultValue, path) && !schemaHasPath(manifest.state.schema, path)) fail("$.views.bindings", "State path is not declared in the schema or default");
  };
  const binding = (value: GizmoViewBindingV2): void => {
    const path = value.path ?? [];
    bindingPath(path);
    switch (value.source) {
      case "constant": if (value.value === undefined || value.operation !== undefined || value.name !== undefined || path.length) fail("$.views.bindings", "Constant binding requires only a value"); break;
      case "input": case "output": {
        const operation = value.operation === undefined ? undefined : operations.get(value.operation);
        if (value.value !== undefined || value.name === undefined || !operation) fail("$.views.bindings", "Binding requires a known operation and port name");
        const source = (value.source === "input" ? operation.inputs : operation.outputs)?.find(port => port.name === value.name);
        if (!source) fail("$.views.bindings", "Unknown input/output port");
        if (path.length) {
          if (source.multiple && !arrayIndex(path[0]!)) fail("$.views.bindings", "Multiple-value bindings require an array index");
          const valuePath = source.multiple ? path.slice(1) : path;
          if (["text", "markdown", "number", "boolean"].includes(source.type) && valuePath.length) fail("$.views.bindings", "Primitive values have no child fields");
        }
        if (source.schema !== undefined && path.length && !schemaHasPath(source.schema, path, source.multiple ?? false)) fail("$.views.bindings", "Binding path is not declared by the port schema");
        break;
      }
      case "state":
        if (value.value !== undefined || value.operation !== undefined || value.name !== undefined) fail("$.views.bindings", "State bindings use only a path");
        statePath(path); break;
      case "item": if (value.value !== undefined || value.operation !== undefined || value.name !== undefined) fail("$.views.bindings", "Item bindings use only a path"); break;
      case "run": if (value.value !== undefined || path.length || value.name === undefined || !["id", "status", "error", "operationID", "requestID"].includes(value.name) || (value.operation !== undefined && !operations.has(value.operation))) fail("$.views.bindings", "Invalid run binding"); break;
    }
  };
  const ids = new Set<string>();
  const view = (value: GizmoViewV2): void => {
    identifier(value.id, "$.views.id"); nonempty(value.component, "$.views.component");
    if (ids.has(value.id)) fail("$.views", "Duplicate view ID"); ids.add(value.id);
    if (ids.size > gizmoProtocolLimitsV2.maxViews) fail("$.views", "Too many views");
    for (const [name, source] of Object.entries(value.bindings ?? {})) { nonempty(name, "$.views.bindings"); binding(source); }
    unique((value.controls ?? []).map(control => control.id), "$.views.controls");
    for (const control of value.controls ?? []) {
      if (control.binding) binding(control.binding);
      if (control.kind === "select" && !(control.options ?? []).length) fail("$.views.controls", "Select controls require options");
    }
    unique((value.actions ?? []).map(action => action.id), "$.views.actions");
    for (const action of value.actions ?? []) {
      nonempty(action.event, "$.views.actions"); const target = operations.get(action.operation);
      if (!target) fail("$.views.actions", "Action refers to unknown operation");
      for (const [name, source] of Object.entries(action.inputs ?? {})) {
        const input = target.inputs?.find(port => port.name === name);
        if (!input) fail("$.views.actions", "Action supplies unknown input");
        binding(source);
        if (source.source === "constant") validateGizmoValueV2(source.value, input.type, input.multiple ?? false, input.schema);
      }
      if (action.stateTarget !== undefined) statePath(action.stateTarget);
    }
    for (const child of value.children ?? []) view(child);
  };
  for (const item of manifest.views ?? []) view(item);
  if (manifest.experience === "app" && !(manifest.views ?? []).length) fail("$.views", "An app requires at least one view");
}

export function validateGizmoArtifactReferenceV2(value: unknown): asserts value is GizmoArtifactReferenceV2 {
  checkWire(value, "GizmoArtifactReferenceV2");
  const reference = value as GizmoArtifactReferenceV2;
  identifier(reference.id, "$.artifact.id"); identifier(reference.revision ?? "1", "$.artifact.revision"); bindingPath(reference.path ?? []);
}
/** When supplied, targetPort validates inline data. The host validates artifact payloads after resolution. */
export function validateGizmoInputBindingV2(value: unknown, targetPort?: GizmoPortV2): asserts value is GizmoInputBindingV2 {
  checkWire(value, "GizmoInputBindingV2");
  if (targetPort !== undefined) { checkWire(targetPort, "GizmoPortV2"); port(targetPort); }
  const binding = value as GizmoInputBindingV2;
  if (binding.kind === "inline") {
    if (binding.value === undefined || binding.artifact !== undefined) fail("$.binding", "Inline binding requires exactly a value");
    validateGizmoValueV2(binding.value, targetPort?.type, targetPort?.multiple ?? false, targetPort?.schema);
  } else {
    if (binding.artifact === undefined || binding.value !== undefined) fail("$.binding", "Artifact binding requires exactly a reference");
    validateGizmoArtifactReferenceV2(binding.artifact);
  }
}
export function validateGizmoArtifactV2(value: unknown): asserts value is GizmoArtifactV2 {
  checkWire(value, "GizmoArtifactV2");
  const artifact = value as GizmoArtifactV2;
  identifier(artifact.id, "$.artifact.id"); identifier(artifact.revision ?? "1", "$.artifact.revision");
  validateGizmoValueV2(artifact.value, artifact.type, artifact.multiple ?? false, artifact.schema);
  for (const reference of artifact.derivedFrom ?? []) validateGizmoArtifactReferenceV2(reference);
  for (const id of Object.values(artifact.producer)) identifier(id, "$.artifact.producer");
}
export function validateGizmoRunV2(value: unknown): asserts value is GizmoRunV2 {
  checkWire(value, "GizmoRunV2");
  const run = value as GizmoRunV2;
  for (const id of [run.id, run.gizmoID, run.gizmoRevision, run.operationID, run.parentRunID, run.sessionID, run.requestID]) if (id !== undefined) identifier(id, "$.run");
  for (const [name, binding] of Object.entries(run.inputs ?? {})) { identifier(name, "$.run.inputs"); validateGizmoInputBindingV2(binding); }
  for (const [name, reference] of Object.entries(run.outputs ?? {})) { identifier(name, "$.run.outputs"); validateGizmoArtifactReferenceV2(reference); }
}
