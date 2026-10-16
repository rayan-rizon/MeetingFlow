import { NextResponse } from "next/server";
import { userFailure } from "./user-errors";

export function billingErrorResponse(operation: "checkout" | "portal", status: number, details: unknown) {
  const reference = `MF-${crypto.randomUUID()}`;
  console.error(`[billing] ${operation} failed`, { reference, status, details });
  const serverMessage = details && typeof details === "object" && "error" in details ? details.error : undefined;
  const failure = userFailure(operation, undefined, status, serverMessage);
  return NextResponse.json({ error: failure.recovery === "edit" ? serverMessage : failure.message, reference }, { status });
}
