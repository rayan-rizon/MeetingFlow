/**
 * Platform marks. Native SVG icons with zero runtime dependencies.
 */

type IconProps = {
  className?: string;
  size?: number;
};

export function AppleIcon({ className, size = 18 }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="currentColor"
      className={className}
      aria-hidden="true"
      focusable="false"
    >
      <path d="M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701" />
    </svg>
  );
}

export function WindowsIcon({ className, size = 18 }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="currentColor"
      className={className}
      aria-hidden="true"
      focusable="false"
    >
      <path d="M3 5.5 10.2 4.5V11.4H3V5.5Zm8.4-1.2L21 3v8.4h-9.6V4.3ZM3 12.6h7.2v6.9L3 18.5v-5.9Zm8.4 0H21V21l-9.6-1.3v-7.1Z" />
    </svg>
  );
}

export function ZoomIcon({ className, size = 18 }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="none"
      className={className}
      aria-hidden="true"
      focusable="false"
    >
      <rect width="24" height="24" rx="5" fill="#2D8CFF" />
      <path
        d="M4.5 9C4.5 7.619 5.619 6.5 7 6.5H13C14.381 6.5 15.5 7.619 15.5 9V15C15.5 16.381 14.381 17.5 13 17.5H7C5.619 17.5 4.5 16.381 4.5 15V9Z"
        fill="white"
      />
      <path
        d="M16.5 10.25L19.2 8.225C19.5 8 20 8.212 20 8.6V15.4C20 15.788 19.5 16 19.2 15.775L16.5 13.75V10.25Z"
        fill="white"
      />
    </svg>
  );
}

export function GoogleMeetIcon({ className, size = 18 }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="none"
      className={className}
      aria-hidden="true"
      focusable="false"
    >
      <rect width="24" height="24" rx="5" fill="#00832D" fillOpacity="0.15" />
      <path
        d="M15 8.5V6.5C15 5.67 14.33 5 13.5 5H4.5C3.67 5 3 5.67 3 6.5V17.5C3 18.33 3.67 19 4.5 19H13.5C14.33 19 15 18.33 15 17.5V15.5L19.5 19.5V4.5L15 8.5Z"
        fill="#00AC47"
      />
      <path d="M15 12L19.5 15.5V8.5L15 12Z" fill="#00832D" />
      <path d="M13.5 5H4.5C3.67 5 3 5.67 3 6.5V12L8 8.5L13.5 12V5Z" fill="#FFBA00" fillOpacity="0.25" />
      <path d="M3 12V17.5C3 18.33 3.67 19 4.5 19H13.5V12L8.5 15.5L3 12Z" fill="#0066DA" fillOpacity="0.35" />
      <path d="M13.5 5L8.5 8.5L3 6.5C3 5.67 3.67 5 4.5 5H13.5Z" fill="#EA4335" />
      <path d="M3 17.5C3 18.33 3.67 19 4.5 19H13.5L8.5 15.5L3 17.5Z" fill="#00AC47" />
    </svg>
  );
}

export function TeamsIcon({ className, size = 18 }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="none"
      className={className}
      aria-hidden="true"
      focusable="false"
    >
      <rect width="24" height="24" rx="5" fill="#464EB8" fillOpacity="0.18" />
      <circle cx="16" cy="7.5" r="2.5" fill="#5059C9" />
      <path
        d="M13.5 11H18.5C19.33 11 20 11.67 20 12.5V15.5C20 16.33 19.33 17 18.5 17H13.5V11Z"
        fill="#5059C9"
      />
      <circle cx="9" cy="8.5" r="3.5" fill="#7B83EB" />
      <path
        d="M5.5 13H12.5C13.33 13 14 13.67 14 14.5V18.5C14 19.33 13.33 20 12.5 20H5.5C4.67 20 4 19.33 4 18.5V14.5C4 13.67 4.67 13 5.5 13Z"
        fill="#6264A7"
      />
      <path
        d="M7 14.5H11V16H9.75V19H8.25V16H7V14.5Z"
        fill="white"
      />
    </svg>
  );
}

export function WebexIcon({ className, size = 18 }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="none"
      className={className}
      aria-hidden="true"
      focusable="false"
    >
      <rect width="24" height="24" rx="5" fill="#00BC70" fillOpacity="0.15" />
      <circle cx="8" cy="8" r="3" fill="#00BC70" />
      <circle cx="16" cy="8" r="3" fill="#009CDE" />
      <circle cx="8" cy="16" r="3" fill="#6A49FF" />
      <circle cx="16" cy="16" r="3" fill="#FF5E00" />
    </svg>
  );
}

export function SlackIcon({ className, size = 18 }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="none"
      className={className}
      aria-hidden="true"
      focusable="false"
    >
      <rect width="24" height="24" rx="5" fill="#ECB22E" fillOpacity="0.15" />
      <path d="M5.5 10a1.5 1.5 0 1 1 0-3h3v3h-3zM10 5.5A1.5 1.5 0 0 1 11.5 4h0a1.5 1.5 0 0 1 1.5 1.5V10h-3V5.5z" fill="#E01E5A" />
      <path d="M14 5.5A1.5 1.5 0 1 1 17 5.5h0a1.5 1.5 0 0 1-1.5 1.5H14V5.5zm4.5 4.5A1.5 1.5 0 0 1 20 11.5h0a1.5 1.5 0 0 1-1.5 1.5H14v-3h4.5z" fill="#36C5F0" />
      <path d="M18.5 14a1.5 1.5 0 1 1 0 3h-3v-3h3zm-4.5 4.5a1.5 1.5 0 0 1-1.5 1.5h0a1.5 1.5 0 0 1-1.5-1.5V14h3v4.5z" fill="#2EB67D" />
      <path d="M10 18.5A1.5 1.5 0 1 1 7 18.5h0a1.5 1.5 0 0 1 1.5-1.5H10v3zm-4.5-4.5A1.5 1.5 0 0 1 4 12.5h0A1.5 1.5 0 0 1 5.5 11H10v3H5.5z" fill="#ECB22E" />
    </svg>
  );
}

export function DiscordIcon({ className, size = 18 }: IconProps) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="currentColor"
      className={className}
      aria-hidden="true"
      focusable="false"
    >
      <path d="M20.317 4.37a19.791 19.791 0 0 0-4.885-1.515.074.074 0 0 0-.079.037c-.21.375-.444.864-.608 1.25a18.27 18.27 0 0 0-5.487 0 12.64 12.64 0 0 0-.617-1.25.077.077 0 0 0-.079-.037A19.736 19.736 0 0 0 3.677 4.37a.07.07 0 0 0-.032.027C.533 9.046-.32 13.58.099 18.057a.082.082 0 0 0 .031.057 19.9 19.9 0 0 0 5.993 3.03.078.078 0 0 0 .084-.028c.462-.63.874-1.295 1.226-1.994.021-.041.001-.09-.041-.106a13.107 13.107 0 0 1-1.872-.892.077.077 0 0 1-.008-.128 10.2 10.2 0 0 0 .372-.292.074.074 0 0 1 .077-.01c3.929 1.793 8.18 1.793 12.061 0a.074.074 0 0 1 .078.01c.12.098.246.198.373.292a.077.077 0 0 1-.006.127 12.299 12.299 0 0 1-1.873.894.077.077 0 0 0-.041.107c.36.698.772 1.362 1.225 1.993a.076.076 0 0 0 .084.028 19.839 19.839 0 0 0 6.002-3.03.077.077 0 0 0 .032-.054c.5-5.177-.838-9.674-3.549-13.66a.061.061 0 0 0-.031-.028zM8.02 15.33c-1.183 0-2.157-1.085-2.157-2.419 0-1.333.956-2.419 2.157-2.419 1.21 0 2.176 1.096 2.157 2.42 0 1.333-.956 2.418-2.157 2.418zm7.975 0c-1.183 0-2.157-1.085-2.157-2.419 0-1.333.955-2.419 2.157-2.419 1.21 0 2.176 1.096 2.157 2.42 0 1.333-.946 2.418-2.157 2.418z" />
    </svg>
  );
}
