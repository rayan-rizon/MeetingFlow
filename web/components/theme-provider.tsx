"use client";

import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useState,
} from "react";

export type Theme = "light" | "dark";
export type ThemePreference = "system" | "light" | "dark";

interface ThemeContextValue {
  /** The active theme currently applied to the document ("light" | "dark") */
  theme: Theme;
  /** The user's preference ("system" | "light" | "dark") */
  preference: ThemePreference;
  setTheme: (preference: ThemePreference) => void;
  toggleTheme: () => void;
}

const ThemeContext = createContext<ThemeContextValue | undefined>(undefined);

const STORAGE_KEY = "meeting-flow-theme";

function getSystemTheme(): Theme {
  if (typeof window === "undefined") return "light";
  return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
}

function resolveTheme(preference: ThemePreference): Theme {
  if (preference === "system") {
    return getSystemTheme();
  }
  return preference;
}

function applyTheme(theme: Theme) {
  if (typeof document === "undefined") return;
  const root = document.documentElement;
  root.setAttribute("data-theme", theme);
  if (theme === "light") {
    root.classList.add("light");
    root.classList.remove("dark");
  } else {
    root.classList.add("dark");
    root.classList.remove("light");
  }
}

function getInitialPreference(): ThemePreference {
  if (typeof window === "undefined") return "system";
  try {
    const stored = localStorage.getItem(STORAGE_KEY) as ThemePreference | null;
    if (stored === "light" || stored === "dark" || stored === "system") {
      return stored;
    }
  } catch {}
  return "system";
}

function getInitialTheme(): Theme {
  if (typeof window === "undefined") return "light";
  try {
    const pref = getInitialPreference();
    return resolveTheme(pref);
  } catch {
    return getSystemTheme();
  }
}

export function ThemeProvider({ children }: { children: React.ReactNode }) {
  const [preference, setPreferenceState] = useState<ThemePreference>(getInitialPreference);
  const [theme, setThemeState] = useState<Theme>(getInitialTheme);

  // Initialize and ensure theme is applied on client mount
  useEffect(() => {
    const initialPref = getInitialPreference();
    const resolved = resolveTheme(initialPref);
    // Intentional post-hydration sync of persisted preference with the DOM.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setPreferenceState(initialPref);
    setThemeState(resolved);
    applyTheme(resolved);
  }, []);

  // Listen for real-time OS system theme changes
  useEffect(() => {
    if (typeof window === "undefined") return;
    const mql = window.matchMedia("(prefers-color-scheme: dark)");

    const handleSystemChange = () => {
      setPreferenceState((currentPref) => {
        if (currentPref === "system") {
          const nextTheme: Theme = mql.matches ? "dark" : "light";
          setThemeState(nextTheme);
          applyTheme(nextTheme);
        }
        return currentPref;
      });
    };

    mql.addEventListener("change", handleSystemChange);
    return () => mql.removeEventListener("change", handleSystemChange);
  }, []);

  // Sync theme changes across browser tabs
  useEffect(() => {
    if (typeof window === "undefined") return;
    const handleStorage = (e: StorageEvent) => {
      if (e.key === STORAGE_KEY) {
        const nextPref = (e.newValue as ThemePreference) || "system";
        setPreferenceState(nextPref);
        const resolved = resolveTheme(nextPref);
        setThemeState(resolved);
        applyTheme(resolved);
      }
    };
    window.addEventListener("storage", handleStorage);
    return () => window.removeEventListener("storage", handleStorage);
  }, []);

  const setTheme = useCallback((nextPref: ThemePreference) => {
    setPreferenceState(nextPref);
    const resolved = resolveTheme(nextPref);
    setThemeState(resolved);
    applyTheme(resolved);
    try {
      localStorage.setItem(STORAGE_KEY, nextPref);
    } catch {}
  }, []);

  const toggleTheme = useCallback(() => {
    if (preference === "system") {
      // From system, switch to the opposite of current resolved theme
      const opposite: Theme = theme === "light" ? "dark" : "light";
      setTheme(opposite);
    } else {
      const systemTheme = getSystemTheme();
      if (preference !== systemTheme) {
        // Switch to match system theme
        setTheme(systemTheme);
      } else {
        // Cycle back to following system dynamically
        setTheme("system");
      }
    }
  }, [preference, theme, setTheme]);

  return (
    <ThemeContext.Provider value={{ theme, preference, setTheme, toggleTheme }}>
      {children}
    </ThemeContext.Provider>
  );
}

const DEFAULT_THEME_CONTEXT: ThemeContextValue = {
  theme: "dark",
  preference: "system",
  setTheme: () => {},
  toggleTheme: () => {},
};

export function useTheme() {
  const context = useContext(ThemeContext);
  return context ?? DEFAULT_THEME_CONTEXT;
}
