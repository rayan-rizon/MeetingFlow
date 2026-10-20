import { redirect } from "next/navigation";

export default function PreferencesRedirect() {
  redirect("/dashboard/profiles#shared-preferences");
}
