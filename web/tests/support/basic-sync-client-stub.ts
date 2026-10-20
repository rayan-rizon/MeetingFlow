export const syncClientState = { session: { user: { id: "account-a" }, access_token: "token-a" } as null | { user: { id: string }; access_token: string }, error: null };
export function createClient() { return { auth: { async getSession() { return { data: { session: syncClientState.session }, error: syncClientState.error }; } } }; }
