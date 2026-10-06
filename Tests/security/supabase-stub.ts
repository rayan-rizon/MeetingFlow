// Test-only adapter: production handlers execute unchanged under an import map.
// deno-lint-ignore no-explicit-any
export let client: any;
// deno-lint-ignore no-explicit-any
export function setClient(value: any) { client = value; }
export function createClient<T = unknown>(..._args: unknown[]) { return client; }
