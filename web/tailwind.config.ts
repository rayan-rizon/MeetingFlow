import type { Config } from "tailwindcss";

const config: Config = {
  content: [
    "./app/**/*.{ts,tsx}",
    "./components/**/*.{ts,tsx}",
    "./lib/**/*.{ts,tsx}"
  ],
  theme: {
    extend: {
      colors: {
        graphite: "#0a0d12",
        ember: {
          "100": "#fef0c7",
          "200": "#fbd971",
          "300": "#f6a50d",
          "400": "#e08c0b",
          "500": "#c57309",
          DEFAULT: "#f6a50d",
        },
        cyan: "#66d9e8",
        shell: "#f6efe6"
      },
      fontFamily: {
        display: ["var(--font-display)"],
        sans: ["var(--font-body)"]
      },
      boxShadow: {
        halo: "0 30px 80px rgba(7, 10, 16, 0.45)",
        panel: "0 14px 40px rgba(0, 0, 0, 0.28)"
      },
      backgroundImage: {
        "radial-grid":
          "radial-gradient(circle at top, rgba(246, 165, 13, 0.12), transparent 30%), radial-gradient(circle at 70% 20%, rgba(102, 217, 232, 0.1), transparent 24%)"
      }
    }
  },
  plugins: []
};

export default config;
