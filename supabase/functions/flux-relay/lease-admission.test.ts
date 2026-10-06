import { assertEquals } from "jsr:@std/assert";
import { classifyLeaseAdmissionFailure } from "./lease-admission.ts";

Deno.test("lease admission maps verification, concurrency, and provider failures", () => {
  assertEquals(classifyLeaseAdmissionFailure("P0002", "not verified", "flux"), {
    status: 403,
    error: "Confirm your email address to start live transcription.",
  });
  assertEquals(
    classifyLeaseAdmissionFailure("P0001", "already active", "soniox"),
    { status: 409, error: "This Soniox lane is already active" },
  );
  assertEquals(
    classifyLeaseAdmissionFailure("P0001", "already active", "nova3"),
    {
      status: 409,
      error: "This Nova-3 lane is already active",
    },
  );
  assertEquals(
    classifyLeaseAdmissionFailure("XX000", "database unavailable", "flux"),
    {
      status: 503,
      error: "Usage reservation failed",
    },
  );
});
