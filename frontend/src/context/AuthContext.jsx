import { createContext, useContext, useEffect, useState } from "react";
import { supabase } from "../services/supabase.js";
import { authService } from "../services/auth.js";
import { provisionUser } from "../services/api.js";

export const AuthContext = createContext(null);

export function useAuth() {
  const context = useContext(AuthContext);
  if (!context) throw new Error("useAuth must be used within AuthProvider");
  return context;
}

export function AuthProvider({ children }) {
  const [user, setUser] = useState(null);
  const [sessionReady, setSessionReady] = useState(false);
  const [profileReady, setProfileReady] = useState(null);
  const [profileError, setProfileError] = useState(null);
  const [profileAttempt, setProfileAttempt] = useState(0);
  const userId = user?.id;
  const onInvitePage = window.location.pathname.startsWith("/accept-invite/") || /^#accept-invite\/[a-f0-9-]+$/i.test(window.location.hash);

  useEffect(() => {
    const { data: { subscription } } = supabase.auth.onAuthStateChange((_event, session) => {
      setUser(session?.user ?? null);
      setSessionReady(true);
    });
    return () => subscription.unsubscribe();
  }, []);

  useEffect(() => {
    setProfileError(null);
    if (!userId || onInvitePage) {
      setProfileReady(null);
      return;
    }

    let active = true;
    provisionUser().then(() => {
      if (active) setProfileReady(userId);
    }).catch(error => {
      if (active) setProfileError({ userId, message: error.message });
    });
    return () => { active = false; };
  }, [userId, onInvitePage, profileAttempt]);

  const loading = !sessionReady ||
    Boolean(userId && !onInvitePage && profileReady !== userId && profileError?.userId !== userId);

  async function login(email, password) {
    try {
      const data = await authService.signIn(email, password);
      return { success: true, data };
    } catch (error) {
      return { success: false, error };
    }
  }

  async function signup(email, password) {
    try {
      const data = await authService.signUp(email, password);
      return { success: true, data };
    } catch (error) {
      return { success: false, error };
    }
  }

  async function logout() {
    try {
      await authService.signOut();
    } catch (error) {
      console.error("Logout error", error);
    }
  }

  return (
    <AuthContext.Provider value={{
      user, loading, login, signup, logout,
      profileError: profileError?.userId === userId ? profileError?.message : null,
      retryProfile: () => setProfileAttempt(attempt => attempt + 1),
    }}>
      {children}
    </AuthContext.Provider>
  );
}
