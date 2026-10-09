/**
 * Compares a presented secret with the expected one in constant time.
 *
 * Both values are hashed first, so the comparison always covers 32 bytes and
 * leaks neither the expected length nor the length of a matching prefix.
 */
export async function secretsMatch(presented: string | null, expected: string): Promise<boolean> {
  if (!expected || presented === null) return false;
  const encoder = new TextEncoder();
  const [a, b] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(presented)),
    crypto.subtle.digest("SHA-256", encoder.encode(expected)),
  ]);
  const left = new Uint8Array(a);
  const right = new Uint8Array(b);
  let diff = 0;
  for (let i = 0; i < left.length; i++) diff |= left[i] ^ right[i];
  return diff === 0;
}
