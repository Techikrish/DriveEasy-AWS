import { Link, NavLink, Outlet, useNavigate } from "react-router-dom";

import { useAuth } from "../auth";

function Logo() {
  return (
    <Link className="brand" to="/" aria-label="DriveEasy home">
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
  );
}

export function Layout() {
  const { user, logout } = useAuth();
  const navigate = useNavigate();
  const staff = user?.role === "staff" || user?.role === "admin";

  function handleLogout() {
    logout();
    navigate("/");
  }

  return (
    <div className="app-shell">
      <header className="site-header">
        <div className="shell header-inner">
          <Logo />

          <nav className="main-nav" aria-label="Main">
            <NavLink to="/" end>
              Find a car
            </NavLink>
            {user && <NavLink to="/bookings">My trips</NavLink>}
            {staff && <NavLink to="/admin">Fleet desk</NavLink>}
          </nav>

          <div className="header-account">
            {user ? (
              <>
                <span className="account-name" title={user.email}>
                  {user.full_name.split(" ")[0]}
                </span>
                <button className="text-button" type="button" onClick={handleLogout}>
                  Sign out
                </button>
              </>
            ) : (
              <Link className="button button-small" to="/login">
                Sign in
              </Link>
            )}
          </div>
        </div>
      </header>

      <main>
        <Outlet />
      </main>

      <footer className="site-footer">
        <div className="shell footer-inner">
          <div>
            <Logo />
            <p className="footer-note">
              A production-style car rental platform built to teach AWS end to end.
            </p>
          </div>
          <div className="footer-links">
            <Link to="/">Search</Link>
            <Link to="/bookings">My trips</Link>
            <a href="/docs" onClick={(event) => event.preventDefault()} title="API docs run on the API host">
              API docs
            </a>
          </div>
        </div>
        <div className="shell footer-legal">
          <span>Demo application. Payments are simulated.</span>
          <span>DriveEasy · {new Date().getFullYear()}</span>
        </div>
      </footer>
    </div>
  );
}
