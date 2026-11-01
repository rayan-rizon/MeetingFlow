export type LeaseAdmissionFailure = {
  status: number;
  error: string;
};

export function classifyLeaseAdmissionFailure(
  code: string | undefined,
  message: string | undefined,
  engine: "flux" | "nova3" | "soniox" | "assemblyai" | "assemblyai-english",
): LeaseAdmissionFailure {
  if (code === "P0002" || /not verified/i.test(message ?? "")) {
    return {
      status: 403,
      error: "Confirm your email address to start live transcription.",
    };
  }
  if (/already active/i.test(message ?? "")) {
    return {
      status: 409,
      error: `This ${
        engine === "nova3" ? "Nova-3" : engine === "soniox" ? "Soniox" : engine.startsWith("assemblyai") ? "AssemblyAI" : "Flux"
      } lane is already active`,
    };
  }
  return { status: 503, error: "Usage reservation failed" };
}
