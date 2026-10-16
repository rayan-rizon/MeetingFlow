/**
 * Cookie names for cards a user can close for good. Kept out of the client
 * component that sets them: a server component importing a plain constant from
 * a "use client" module receives a client reference, not the string, and its
 * cookie lookup silently never matches.
 */
export const GETTING_STARTED_COOKIE = "mf_getting_started_dismissed";
