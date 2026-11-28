import type { ReactNode } from "react";

export function StatusBadge({ status }: { status: string }) {
  return <span className={`status-badge status-${status}`}>{label(status)}</span>;
}

function label(status: string) {
  const labels: Record<string, string> = {
    pending: "Hold",
    confirmed: "Confirmed",
    active: "On the road",
    completed: "Completed",
    cancelled: "Cancelled",
    expired: "Expired",
    available: "Available",
    maintenance: "Maintenance",
    retired: "Retired",
    uploaded: "Uploaded",
    verified: "Verified",
    rejected: "Rejected",
    authorized: "Authorized",
    captured: "Paid",
    refunded: "Refunded",
    failed: "Failed",
  };
  return labels[status] ?? status;
}

export function Pill({ children, tone = "neutral" }: { children: ReactNode; tone?: string }) {
  return <span className={`pill pill-${tone}`}>{children}</span>;
}

export function SectionHeading({
  eyebrow,
  title,
  copy,
  action,
}: {
  eyebrow?: string;
  title: string;
  copy?: string;
  action?: ReactNode;
}) {
  return (
    <div className="section-heading">
      <div>
        {eyebrow && <span className="eyebrow">{eyebrow}</span>}
        <h2>{title}</h2>
        {copy && <p>{copy}</p>}
      </div>
      {action}
    </div>
  );
}

export function EmptyState({
  title,
  copy,
  action,
}: {
  title: string;
  copy: string;
  action?: ReactNode;
}) {
  return (
    <div className="empty-state">
      <span className="empty-mark" aria-hidden="true">
        ◌
      </span>
      <h3>{title}</h3>
      <p>{copy}</p>
      {action}
    </div>
  );
}

export function InlineError({ message }: { message: string | null }) {
  if (!message) return null;
  return (
    <div className="inline-error" role="alert">
      {message}
    </div>
  );
}

export function Spinner({ label = "Loading" }: { label?: string }) {
  return (
    <div className="loading-row" role="status">
      <span className="spinner" aria-hidden="true" />
      <span>{label}…</span>
    </div>
  );
}
