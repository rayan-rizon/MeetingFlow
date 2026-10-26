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

export function userFailure(operation: UserOperation, error?: unknown, status?: number, serverMessage?: unknown): UserFailure {
  if (error instanceof UserRequestError) return error.failure;
  const code = error && typeof error === "object" && "code" in error ? error.code : undefined;
  const sdkStatus = error && typeof error === "object" && "status" in error ? error.status : undefined;
  const httpStatus = status ?? (typeof sdkStatus === "number" ? sdkStatus : undefined);
  const missingSession = error && typeof error === "object" && "name" in error && error.name === "AuthSessionMissingError";
  if (httpStatus === 401 || missingSession || ["session_not_found", "session_expired", "refresh_token_not_found", "refresh_token_already_used", "bad_jwt"].includes(String(code))) {
    if (operation === "password") return { message: "This reset link no longer works. Request a new link to choose your password.", recovery: "reset" };
    return { message: "Your sign-in has expired. Sign in again, then return to this page.", recovery: "signin" };
  }
  if (code === "user_banned") return { message: "This account is restricted. Contact support to review your access.", recovery: "support", support: true };
  if (code === "otp_expired" || code === "flow_state_expired") {
    return { message: "This reset link has expired. Request a new link to choose your password.", recovery: "reset" };
  }
  if (code === "same_password") return { message: "Choose a password different from your current password.", recovery: "edit" };
  if (code === "weak_password") return { message: "Choose a stronger password with at least 8 characters, including letters, numbers and symbols.", recovery: "edit" };
  if (httpStatus === 429 || code === "over_request_rate_limit" || code === "over_email_send_rate_limit") {
    return { message: "Too many attempts. Wait a minute before trying again.", recovery: "retry" };
  }
  if (httpStatus === 403) return { message: "We couldn’t verify this request. Reload the page and try again.", recovery: "reload" };
  if (["signin", "signup", "reset"].includes(operation) && typeof serverMessage === "string" && [
    "Complete the security check and try again.",
    "Security check expired or failed. Please try again.",
    "Verification is temporarily unavailable. Please try again.",
    "Enter valid account details and try again.",
  ].includes(serverMessage)) return { message: serverMessage, recovery: "retry" };
  if (operation === "delete" && httpStatus === 409) return { message: "Cancel your subscription in Billing first. Once it is set to end, you can delete your account.", recovery: "billing" };
  if (operation === "delete" && httpStatus === 501) return { message: "Account deletion is temporarily unavailable. Contact support for help.", recovery: "support", support: true };
  if (operation === "delete" && httpStatus !== undefined && httpStatus >= 500) {
    return { message: "We couldn’t confirm your account was deleted. Reload this page to check before trying again, or contact support so we can check the request.", recovery: "reload", support: true };
  }
  if (operation === "checkout" && typeof serverMessage === "string" && promoMessages.has(serverMessage)) {
    return { message: `${serverMessage} Edit or remove the promo code, then try again.`, recovery: "edit" };
  }
  if (operation === "checkout" && serverMessage === "This price changed. Reload Billing before continuing.") return { message: serverMessage, recovery: "reload" };
  if (operation === "checkout" && httpStatus === 403) return { message: "Credit Boost packs are for paid plans. Choose a plan to get more credits every month.", recovery: "reload" };
  if (operation === "checkout" && httpStatus === 409) return { message: "Another checkout is being prepared. Wait a moment and try again with the same selection.", recovery: "retry" };
  if (operation === "portal" && httpStatus === 404) return { message: "We couldn’t find an active subscription to manage. Reload Billing to check your current plan before trying again.", recovery: "reload" };
  if (operation === "checkout" && httpStatus === 400) return { message: "This checkout option is no longer available. Reload Billing to see the current plans and credit packs.", recovery: "reload" };
  if ((operation === "checkout" || operation === "portal") && httpStatus !== undefined && httpStatus >= 500) {
    const message = operation === "checkout"
      ? "Couldn’t start checkout because billing is temporarily unavailable. Try again; if it continues, contact support so we can check your account."
      : "Billing settings are temporarily unavailable. Try again; if it continues, contact support so we can check your account.";
    return { message, recovery: "retry", support: true };
  }
  return { message: fallback[operation], recovery: operation === "delete" ? "reload" : "retry" };
}

export async function readUserResponse<T>(response: Response, operation: UserOperation): Promise<T> {
  const payload = await response.json().catch(() => null);
  if (!response.ok || !payload || typeof payload !== "object") {
    const failure = userFailure(operation, undefined, response.status, payload?.error);
    if (typeof payload?.reference === "string" && /^MF-[a-f0-9-]{36}$/i.test(payload.reference)) failure.reference = payload.reference;
    throw new UserRequestError(failure);
  }
  return payload as T;
}
