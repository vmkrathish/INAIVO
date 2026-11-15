import { useEffect, useState } from "react";

/** Live result of a CSS media query. Safe where matchMedia does not exist (tests, old browsers): reports `fallback`. */
export function useMediaQuery(query: string, fallback = false): boolean {
  const get = () => (typeof window !== "undefined" && typeof window.matchMedia === "function" ? window.matchMedia(query).matches : fallback);
  const [matches, setMatches] = useState(get);
  useEffect(() => {
    if (typeof window.matchMedia !== "function") return;
    const mq = window.matchMedia(query), on = () => setMatches(mq.matches);
    on(); mq.addEventListener("change", on);
    return () => mq.removeEventListener("change", on);
  }, [query]);
  return matches;
}

/** The sidebar is permanent from this width up; below it, it is a drawer opened from the header. Keep in step with the media queries in styles.css. */
export const DESKTOP_QUERY = "(min-width: 1024px)";
