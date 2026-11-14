import { create } from "zustand";
import { persist } from "zustand/middleware";
import type { z } from "zod";
import type { UserOut } from "@inaivo/contracts";

type User = z.infer<typeof UserOut>;
interface AuthState {
  accessToken: string | null;
  refreshToken: string | null;
  user: User | null;
  setSession: (s: { accessToken: string; refreshToken: string; user: User }) => void;
  setUser: (u: User) => void;
  flagPasswordChange: () => void;
  clear: () => void;
}
export const useAuth = create<AuthState>()(persist(
  (set) => ({
    accessToken: null, refreshToken: null, user: null,
    setSession: (s) => set(s),
    setUser: (user) => set({ user }),
    flagPasswordChange: () => set(st => (st.user && !st.user.mustChangePassword ? { user: { ...st.user, mustChangePassword: true } } : st)),
    clear: () => set({ accessToken: null, refreshToken: null, user: null }),
  }),
  { name: "inaivo-auth" },
));
