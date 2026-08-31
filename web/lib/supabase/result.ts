type SupabaseError = {
  code?: string;
  message: string;
  details?: string;
  hint?: string;
};

type SupabaseResult<T> = {
  data: T;
  error: SupabaseError | null;
};

type SupabaseCountResult = {
  count: number | null;
  error: SupabaseError | null;
};

/**
 * Turn a failed database read into an error-boundary response instead of
 * rendering an authoritative-looking empty list or zero. Keep the provider's
 * message in server logs only; UI error boundaries show safe generic copy.
 */
export function requireSupabaseData<T>(
  result: SupabaseResult<T>,
  operation: string,
): T {
  if (result.error) {
    console.error(`[supabase] ${operation} failed`, {
      code: result.error.code,
      message: result.error.message,
      details: result.error.details,
      hint: result.error.hint,
    });
    throw new Error("data_load_failed");
  }
  return result.data;
}

export function requireSupabaseCount(
  result: SupabaseCountResult,
  operation: string,
): number {
  if (result.error) {
    console.error(`[supabase] ${operation} failed`, {
      code: result.error.code,
      message: result.error.message,
      details: result.error.details,
      hint: result.error.hint,
    });
    throw new Error("data_load_failed");
  }
  return result.count ?? 0;
}
