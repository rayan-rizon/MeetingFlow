import { headers } from "next/headers";
import { buildDownloadCta, type DownloadCta } from "@/lib/downloads";

/**
 * Server-side platform resolution for the signed-in app.
 *
 * Reading the User-Agent header rather than sniffing `navigator` on the client
 * means the right button is in the first HTML response — no icon swap after
 * hydration, and no need to make a layout component interactive just to know
 * which operating system is asking.
 */
export async function getDownloadCta(): Promise<DownloadCta> {
  const headerList = await headers();
  return buildDownloadCta(headerList.get("user-agent") ?? "");
}
