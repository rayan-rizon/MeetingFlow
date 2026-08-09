import { ResetPasswordForm } from "@/components/auth/reset-password-form";

export default function ResetPasswordPage() {
  return (
    <main className="mx-auto flex min-h-[calc(100vh-80px)] max-w-3xl items-center px-6 py-16 md:px-10 lg:px-12">
      <div className="w-full">
        <ResetPasswordForm />
      </div>
    </main>
  );
}
