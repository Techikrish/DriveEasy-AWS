import { useEffect, useState, type FormEvent } from "react";
import { Link, useNavigate, useSearchParams } from "react-router-dom";

import { ApiError } from "../api";
import { useAuth } from "../auth";
import { CarArt } from "../components/CarArt";
import { Field } from "../components/Forms";
import { InlineError } from "../components/Ui";

const demoAccounts = [
  { label: "Customer", email: "customer@driveeasy.dev", password: "Customer123!" },
  { label: "Staff", email: "staff@driveeasy.dev", password: "Staff123!" },
  { label: "Admin", email: "admin@driveeasy.dev", password: "Admin123!" },
];

export function LoginPage() {
  const { user, login, register } = useAuth();
  const navigate = useNavigate();
  const [params] = useSearchParams();
  const next = params.get("next") || "/";

  const [mode, setMode] = useState<"login" | "register">("login");
  const [email, setEmail] = useState("customer@driveeasy.dev");
  const [password, setPassword] = useState("Customer123!");
  const [fullName, setFullName] = useState("");
  const [phone, setPhone] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    if (user) navigate(next, { replace: true });
  }, [user, navigate, next]);

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    setError(null);
    setBusy(true);

    try {
      if (mode === "login") {
        await login(email, password);
      } else {
        await register({
          email,
          password,
          full_name: fullName,
          phone: phone || undefined,
        });
      }
      navigate(next, { replace: true });
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Something went wrong. Try again.");
    } finally {
      setBusy(false);
    }
  }

  function useDemo(account: (typeof demoAccounts)[number]) {
    setMode("login");
    setEmail(account.email);
    setPassword(account.password);
    setError(null);
  }

  return (
    <section className="auth-page">
      <div className="auth-visual">
        <div className="auth-visual-copy">
          <span className="eyebrow">DriveEasy</span>
          <h1>Pick a car. Point it somewhere interesting.</h1>
          <p>
            Search the fleet, hold your dates for fifteen minutes, and finish the paperwork
            from the road.
          </p>
        </div>
        <CarArt category="luxury" className="auth-art" label="A luxury sedan waiting for its next trip" />
        <div className="auth-visual-ticket">
          <span>Next departure</span>
          <strong>San Francisco → Highway 1</strong>
          <small>Tomorrow · 09:00</small>
        </div>
      </div>

      <div className="auth-panel">
        <div className="auth-panel-inner">
          <Link className="brand auth-brand" to="/">
            <svg viewBox="0 0 48 48" className="brand-mark" aria-hidden="true">
              <circle cx="24" cy="24" r="15" fill="none" stroke="currentColor" strokeWidth="3.5" />
              <circle cx="24" cy="24" r="4.5" fill="currentColor" />
              <path
                d="M24 9v10M10 31l10-5M38 31l-10-5"
                stroke="currentColor"
                strokeWidth="3.5"
                strokeLinecap="round"
              />
            </svg>
            <span>
              Drive<em>Easy</em>
            </span>
          </Link>

          <div className="auth-tabs" role="tablist" aria-label="Account access">
            <button
              type="button"
              role="tab"
              aria-selected={mode === "login"}
              className={mode === "login" ? "active" : ""}
              onClick={() => {
                setMode("login");
                setError(null);
              }}
            >
              Sign in
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={mode === "register"}
              className={mode === "register" ? "active" : ""}
              onClick={() => {
                setMode("register");
                setError(null);
              }}
            >
              Create account
            </button>
          </div>

          <form className="stack-form" onSubmit={handleSubmit}>
            {mode === "register" && (
              <>
                <Field label="Full name" htmlFor="full-name">
                  <input
                    id="full-name"
                    value={fullName}
                    onChange={(event) => setFullName(event.target.value)}
                    autoComplete="name"
                    minLength={2}
                    required
                  />
                </Field>
                <Field label="Phone (optional)" htmlFor="phone">
                  <input
                    id="phone"
                    value={phone}
                    onChange={(event) => setPhone(event.target.value)}
                    autoComplete="tel"
                    placeholder="+1 415 555 0100"
                  />
                </Field>
              </>
            )}

            <Field label="Email" htmlFor="email">
              <input
                id="email"
                type="email"
                value={email}
                onChange={(event) => setEmail(event.target.value)}
                autoComplete="email"
                required
              />
            </Field>

            <Field
              label="Password"
              htmlFor="password"
              hint={mode === "register" ? "At least 8 characters." : undefined}
            >
              <input
                id="password"
                type="password"
                value={password}
                onChange={(event) => setPassword(event.target.value)}
                autoComplete={mode === "login" ? "current-password" : "new-password"}
                minLength={mode === "register" ? 8 : 1}
                required
              />
            </Field>

            <InlineError message={error} />

            <button className="button button-wide" type="submit" disabled={busy}>
              {busy ? "Working…" : mode === "login" ? "Sign in" : "Create account"}
            </button>
          </form>

          <div className="demo-accounts">
            <span className="eyebrow">Demo accounts</span>
            <p>Use a seeded account to explore the customer or staff side.</p>
            <div className="demo-account-row">
              {demoAccounts.map((account) => (
                <button
                  key={account.email}
                  type="button"
                  className="chip-button"
                  onClick={() => useDemo(account)}
                >
                  {account.label}
                </button>
              ))}
            </div>
          </div>

          <p className="auth-footnote">
            By continuing you agree to the demo terms. No payment is taken.
          </p>
        </div>
      </div>
    </section>
  );
}
