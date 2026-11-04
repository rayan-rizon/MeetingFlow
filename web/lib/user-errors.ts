export type UserOperation = "checkout" | "portal" | "profile" | "reset-email" | "password" | "delete" | "signin" | "signup" | "reset" | "google" | "apple";
export type UserFailure = {
  message: string;
  recovery: "retry" | "signin" | "reset" | "billing" | "edit" | "reload" | "support";
  reference?: string;
  support?: boolean;
};

const fallback: Record<UserOperation, string> = {
  checkout: "We couldn’t open checkout. Try again using the same plan or credit pack.",
  portal: "We couldn’t open your billing settings. Please try again.",
  profile: "We couldn’t save your display name. Your entry is still here; please try again.",
  "reset-email": "We couldn’t confirm the reset email was sent. Check your inbox before trying again.",
  password: "We couldn’t update your password. Please try again, or request a new reset link.",
  delete: "We couldn’t confirm your account was deleted. Reload this page to check before trying again.",
  signin: "We couldn’t sign you in. Check your email and password, then try again.",
  signup: "We couldn’t create your account. Please try again later.",
  reset: "We couldn’t send a reset link. Please try again later.",
  google: "We couldn’t start Google sign-in. Try again, or use your email and password.",
  apple: "We couldn’t start Apple sign-in. Try again, or choose another sign-in method.",
};

// Only these deliberate product messages may cross the service boundary.
// Unknown provider messages, HTML responses and browser exceptions use safe copy.
const promoMessages = new Set([
  "Invalid promo code.", "Promo code is not active yet.", "Promo code has been fully redeemed.", "Promo code has no valid discount.",
  "Promo code is invalid.", "Promo code is not active.", "Promo code has expired.",
  "Promo code has reached its redemption limit.", "Promo code does not apply to this plan.",
  "Promo codes apply to new subscriptions only. Manage your existing subscription without a promo code.",
  "You have already used this code.", "Promo code is no longer available.",
]);

export class UserRequestError extends Error {
  constructor(readonly failure: UserFailure) { super(failure.message); }
}

function errorDetails(error: unknown) {
  if (!error || typeof error !== "object") return {};
  return {
    code: "code" in error ? error.code : undefined,
    status: "status" in error ? error.status : undefined,
    name: "name" in error ? error.name : undefined,
  };
}

const SESSION_CODES = ["session_not_found", "session_expired", "refresh_token_not_found", "refresh_token_already_used", "bad_jwt"];

const CODE_FAILURES: Record<string, UserFailure> = {
  user_banned: { message: "This account is restricted. Contact support to review your access.", recovery: "support", support: true },
  otp_expired: { message: "This reset link has expired. Request a new link to choose your password.", recovery: "reset" },
  flow_state_expired: { message: "This reset link has expired. Request a new link to choose your password.", recovery: "reset" },
  same_password: { message: "Choose a password different from your current password.", recovery: "edit" },
  weak_password: { message: "Choose a stronger password with at least 8 characters, including letters, numbers and symbols.", recovery: "edit" },
};

function sessionFailure(operation: UserOperation): UserFailure {
  if (operation === "password") return { message: "This reset link no longer works. Request a new link to choose your password.", recovery: "reset" };
  return { message: "Your sign-in has expired. Sign in again, then return to this page.", recovery: "signin" };
}

function isMissingSession(code: unknown, httpStatus: number | undefined, name: unknown) {
  return httpStatus === 401 || name === "AuthSessionMissingError" || SESSION_CODES.includes(String(code));
}

function statusFailure(code: unknown, httpStatus: number | undefined): UserFailure | undefined {
  if (httpStatus === 429 || ["over_request_rate_limit", "over_email_send_rate_limit"].includes(String(code))) {
    return { message: "Too many attempts. Wait a minute before trying again.", recovery: "retry" };
  }
  if (httpStatus === 403) return { message: "We couldn’t verify this request. Reload the page and try again.", recovery: "reload" };
}

function sharedFailure(operation: UserOperation, code: unknown, httpStatus: number | undefined, name: unknown): UserFailure | undefined {
  if (isMissingSession(code, httpStatus, name)) return sessionFailure(operation);
  if (typeof code === "string" && Object.hasOwn(CODE_FAILURES, code)) return { ...CODE_FAILURES[code] };
  return statusFailure(code, httpStatus);
}

function authFailure(operation: UserOperation, serverMessage: unknown): UserFailure | undefined {
  if (!["signin", "signup", "reset"].includes(operation)) return;
  if (typeof serverMessage !== "string") return;
  if ([
    "Complete the security check and try again.",
    "Security check expired or failed. Please try again.",
    "Verification is temporarily unavailable. Please try again.",
    "Enter valid account details and try again.",
  ].includes(serverMessage)) return { message: serverMessage, recovery: "retry" };
}

function deletionFailure(httpStatus: number | undefined): UserFailure | undefined {
  if (httpStatus === 409) return { message: "Cancel your subscription in Billing first. Once it is set to end, you can delete your account.", recovery: "billing" };
  if (httpStatus === 501) return { message: "Account deletion is temporarily unavailable. Contact support for help.", recovery: "support", support: true };
  if (httpStatus !== undefined && httpStatus >= 500) {
    return { message: "We couldn’t confirm your account was deleted. Reload this page to check before trying again, or contact support so we can check the request.", recovery: "reload", support: true };
  }
}

function checkoutFailure(httpStatus: number | undefined, serverMessage: unknown): UserFailure | undefined {
  if (typeof serverMessage === "string" && promoMessages.has(serverMessage)) {
    return { message: `${serverMessage} Edit or remove the promo code, then try again.`, recovery: "edit" };
  }
  if (serverMessage === "This price changed. Reload Billing before continuing.") return { message: serverMessage, recovery: "reload" };
  if (httpStatus === 409) return { message: "Another checkout is being prepared. Wait a moment and try again with the same selection.", recovery: "retry" };
  if (httpStatus === 400) return { message: "This checkout option is no longer available. Reload Billing to see the current plans and credit packs.", recovery: "reload" };
}

function portalFailure(httpStatus: number | undefined): UserFailure | undefined {
  if (httpStatus === 404) return { message: "We couldn’t find an active subscription to manage. Reload Billing to check your current plan before trying again.", recovery: "reload" };
}

function billingOutageFailure(operation: UserOperation, httpStatus: number | undefined): UserFailure | undefined {
  if (httpStatus === undefined) return;
  if (!(httpStatus >= 500)) return;
  const message = operation === "checkout"
    ? "Couldn’t start checkout because billing is temporarily unavailable. Try again; if it continues, contact support so we can check your account."
    : "Billing settings are temporarily unavailable. Try again; if it continues, contact support so we can check your account.";
  return { message, recovery: "retry", support: true };
}

function operationFailure(operation: UserOperation, httpStatus: number | undefined, serverMessage: unknown) {
  switch (operation) {
    case "delete": return deletionFailure(httpStatus);
    case "checkout": return checkoutFailure(httpStatus, serverMessage) ?? billingOutageFailure(operation, httpStatus);
    case "portal": return portalFailure(httpStatus) ?? billingOutageFailure(operation, httpStatus);
    default: return authFailure(operation, serverMessage);
  }
}

function responseStatus(status: number | undefined, sdkStatus: unknown) {
  return status ?? (typeof sdkStatus === "number" ? sdkStatus : undefined);
}

export function userFailure(operation: UserOperation, error?: unknown, status?: number, serverMessage?: unknown): UserFailure {
  if (error instanceof UserRequestError) return error.failure;
  const details = errorDetails(error);
  const httpStatus = responseStatus(status, details.status);
  return sharedFailure(operation, details.code, httpStatus, details.name)
    ?? operationFailure(operation, httpStatus, serverMessage)
    ?? { message: fallback[operation], recovery: operation === "delete" ? "reload" : "retry" };
}

function isResponsePayload(payload: unknown): payload is Record<string, unknown> {
  return Boolean(payload) && typeof payload === "object";
}

function supportReference(value: unknown) {
  if (typeof value !== "string") return;
  if (/^MF-[a-f0-9-]{36}$/i.test(value)) return value;
}

export async function readUserResponse<T>(response: Response, operation: UserOperation): Promise<T> {
  const payload = await response.json().catch(() => null);
  if (response.ok && isResponsePayload(payload)) return payload as T;
  const failure = userFailure(operation, undefined, response.status, payload?.error);
  const reference = supportReference(payload?.reference);
  if (reference) failure.reference = reference;
  throw new UserRequestError(failure);
}
