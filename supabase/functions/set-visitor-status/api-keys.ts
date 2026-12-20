export type ApiKeyEnvironmentName =
  | "SUPABASE_PUBLISHABLE_KEYS"
  | "SUPABASE_SECRET_KEYS";

/** Parse the named default key from Supabase's JSON-encoded Edge Function env var. */
export function parseDefaultApiKey(
  raw: string | undefined,
  envName: ApiKeyEnvironmentName,
): string {
  if (!raw) throw new Error(`Missing Supabase environment variable: ${envName}`);

  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    throw new Error(`Invalid JSON in Supabase environment variable: ${envName}`);
  }

  if (
    !parsed ||
    typeof parsed !== "object" ||
    Array.isArray(parsed) ||
    typeof (parsed as Record<string, unknown>).default !== "string" ||
    !(parsed as Record<string, string>).default.trim()
  ) {
    throw new Error(`Default API key is missing from Supabase environment variable: ${envName}`);
  }

  return (parsed as Record<string, string>).default;
}

/**
 * New Supabase secret keys are not JWTs. Keep them in apikey only by
 * removing any Authorization header added by supabase-js for the admin client.
 */
export function createSecretKeyFetch(baseFetch: typeof fetch): typeof fetch {
  return (input, init) => {
    const headers = new Headers(input instanceof Request ? input.headers : undefined);
    if (init?.headers) {
      new Headers(init.headers).forEach((value, key) => headers.set(key, value));
    }
    headers.delete("Authorization");
    return baseFetch(input, { ...init, headers });
  };
}
