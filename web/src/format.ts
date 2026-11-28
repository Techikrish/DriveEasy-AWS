export function money(cents: number, currency = "USD"): string {
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency,
    maximumFractionDigits: 2,
  }).format(cents / 100);
}

export function formatDate(value: string, style: "short" | "long" = "short"): string {
  const date = new Date(`${value}T12:00:00`);
  return new Intl.DateTimeFormat("en-US", {
    month: style === "long" ? "long" : "short",
    day: "numeric",
    year: "numeric",
  }).format(date);
}

export function formatDateTime(value: string): string {
  return new Intl.DateTimeFormat("en-US", {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  }).format(new Date(value));
}

export function todayISO(): string {
  return new Date().toISOString().slice(0, 10);
}

export function addDaysISO(value: string, days: number): string {
  const date = new Date(`${value}T12:00:00`);
  date.setDate(date.getDate() + days);
  return date.toISOString().slice(0, 10);
}

export function daysBetween(start: string, end: string): number {
  const a = new Date(`${start}T12:00:00`).getTime();
  const b = new Date(`${end}T12:00:00`).getTime();
  return Math.max(1, Math.round((b - a) / 86_400_000));
}

export function titleCase(value: string): string {
  return value
    .replaceAll("_", " ")
    .replace(/\b\w/g, (letter) => letter.toUpperCase());
}

export function statusLabel(value: string): string {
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
  };
  return labels[value] ?? titleCase(value);
}

export function categoryLabel(value: string): string {
  const labels: Record<string, string> = {
    economy: "Economy",
    compact: "Compact",
    suv: "SUV",
    luxury: "Luxury",
    van: "Van",
  };
  return labels[value] ?? titleCase(value);
}

export function fuelLabel(value: string): string {
  const labels: Record<string, string> = {
    gasoline: "Gasoline",
    hybrid: "Hybrid",
    electric: "Electric",
    diesel: "Diesel",
  };
  return labels[value] ?? titleCase(value);
}
