import { useState, type FormEvent } from "react";
import { ArrowRight, FolderKanban, Heart, LockKeyhole } from "lucide-react";

import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { lovable } from "@/integrations/lovable";
import { supabase } from "@/integrations/supabase/client";

type AuthMode = "signin" | "signup";

export function AuthScreen() {
  const [mode, setMode] = useState<AuthMode>("signin");
  const [displayName, setDisplayName] = useState("");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setMessage("");

    try {
      if (mode === "signup") {
        const { data, error } = await supabase.auth.signUp({
          email: email.trim(),
          password,
          options: {
            emailRedirectTo: window.location.origin,
            data: { display_name: displayName.trim() },
          },
        });
        if (error) throw error;
        if (!data.session) {
          setMessage("Check your email to confirm your account, then sign in.");
        }
      } else {
        const { error } = await supabase.auth.signInWithPassword({
          email: email.trim(),
          password,
        });
        if (error) throw error;
      }
    } catch (error) {
      setMessage(error instanceof Error ? error.message : "We couldn't complete that request.");
    } finally {
      setBusy(false);
    }
  }

  async function signInWith(provider: "google" | "lovable") {
    setBusy(true);
    setMessage("");
    try {
      const { error } = await lovable.auth.signInWithOAuth(provider, {
        redirect_uri: window.location.origin,
      });
      if (error) throw error;
    } catch (error) {
      setMessage(error instanceof Error ? error.message : "Sign-in could not be started.");
      setBusy(false);
    }
  }

  const isSignup = mode === "signup";

  return (
    <main className="auth-screen">
      <section className="auth-panel" aria-labelledby="auth-title">
        <div className="auth-brand">
          <span className="brand-mark" aria-hidden="true"><FolderKanban /></span>
          <span>Pro Tracker</span>
        </div>

        <div className="auth-heading">
          <p className="eyebrow">PROJECT DOCUMENTS</p>
          <h1 id="auth-title">{isSignup ? "Create your account" : "Welcome back"}</h1>
          <p>{isSignup ? "Set up your Pro Tracker workspace." : "Sign in to your Pro Tracker workspace."}</p>
        </div>

        <div className="auth-providers">
          <Button
            type="button"
            variant="outline"
            className="google-auth-button h-11 w-full"
            disabled={busy}
            onClick={() => void signInWith("google")}
          >
            <svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24">
              <path fill="#4285F4" d="M23.49 12.27c0-.79-.07-1.54-.19-2.27H12v4.51h6.47c-.29 1.48-1.14 2.73-2.4 3.58v3h3.86c2.26-2.09 3.56-5.17 3.56-8.82z" />
              <path fill="#34A853" d="M12 24c3.24 0 5.95-1.08 7.93-2.91l-3.86-3c-1.08.72-2.45 1.16-4.07 1.16-3.13 0-5.78-2.11-6.73-4.96H1.29v3.09C3.26 21.3 7.31 24 12 24z" />
              <path fill="#FBBC05" d="M5.27 14.29c-.25-.72-.38-1.49-.38-2.29s.14-1.57.38-2.29V6.62H1.29C.47 8.24 0 10.06 0 12s.47 3.76 1.29 5.38l3.98-3.09z" />
              <path fill="#EA4335" d="M12 4.75c1.77 0 3.35.61 4.6 1.8l3.42-3.42C17.95 1.19 15.24 0 12 0 7.31 0 3.26 2.7 1.29 6.62l3.98 3.09c.95-2.85 3.6-4.96 6.73-4.96z" />
            </svg>
            Continue with Google
          </Button>
          <Button
            type="button"
            variant="outline"
            className="h-11 w-full"
            disabled={busy}
            onClick={() => void signInWith("lovable")}
          >
            <Heart aria-hidden="true" className="text-primary" />
            Continue with Lovable
          </Button>
        </div>

        <div className="auth-divider"><span>or use email</span></div>

        <form className="auth-form" onSubmit={(event) => void submit(event)}>
          {isSignup && (
            <label className="field-label">
              Display name
              <Input
                autoComplete="name"
                value={displayName}
                onChange={(event) => setDisplayName(event.target.value)}
                maxLength={80}
                required
              />
            </label>
          )}
          <label className="field-label">
            Email address
            <Input
              type="email"
              autoComplete="email"
              value={email}
              onChange={(event) => setEmail(event.target.value)}
              required
            />
          </label>
          <label className="field-label">
            Password
            <Input
              type="password"
              autoComplete={isSignup ? "new-password" : "current-password"}
              value={password}
              onChange={(event) => setPassword(event.target.value)}
              minLength={8}
              required
            />
          </label>
          {message && <p className="auth-message" role="status">{message}</p>}
          <Button type="submit" className="h-11 w-full" disabled={busy}>
            <LockKeyhole aria-hidden="true" />
            {isSignup ? "Create account" : "Sign in"}
            <ArrowRight aria-hidden="true" className="ml-auto" />
          </Button>
        </form>

        <p className="auth-switch">
          {isSignup ? "Already have an account?" : "New to Pro Tracker?"}{" "}
          <Button
            type="button"
            variant="link"
            className="h-auto p-0"
            disabled={busy}
            onClick={() => {
              setMessage("");
              setMode(isSignup ? "signin" : "signup");
            }}
          >
            {isSignup ? "Sign in" : "Create an account"}
          </Button>
        </p>
      </section>
      <footer className="auth-footer">Private by design <span aria-hidden="true">·</span> Shared by choice</footer>
    </main>
  );
}