import { useEffect, useState } from "react";
import { Link } from "react-router-dom";

import { api } from "../api";
import { CarArt } from "../components/CarArt";
import { EmptyState, InlineError, Spinner, StatusBadge } from "../components/Ui";
import { formatDate, formatDateTime, money } from "../format";
import type { BookingSummary } from "../types";

const FILTERS = [
  { value: "", label: "All trips" },
  { value: "pending", label: "Holds" },
  { value: "confirmed", label: "Upcoming" },
  { value: "active", label: "On the road" },
  { value: "completed", label: "Past" },
  { value: "cancelled", label: "Cancelled" },
];

export function BookingsPage() {
  const [filter, setFilter] = useState("");
  const [bookings, setBookings] = useState<BookingSummary[]>([]);
  const [total, setTotal] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError(null);

    api
      .bookings(filter || undefined)
      .then((result) => {
        if (!active) return;
        setBookings(result.items);
        setTotal(result.total);
      })
      .catch(() => {
        if (active) setError("Could not load your trips.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [filter]);

  return (
    <section className="shell page-section bookings-page">
      <div className="page-heading">
        <div>
          <span className="eyebrow">Your garage</span>
          <h1>My trips</h1>
          <p>
            {total} {total === 1 ? "reservation" : "reservations"} across the fleet. Holds expire
            after fifteen minutes.
          </p>
        </div>
        <Link className="button" to="/">
          Book another car
        </Link>
      </div>

      <div className="filter-tabs" role="tablist" aria-label="Filter bookings">
        {FILTERS.map((option) => (
          <button
            key={option.value}
            type="button"
            role="tab"
            aria-selected={filter === option.value}
            className={filter === option.value ? "active" : ""}
            onClick={() => setFilter(option.value)}
          >
            {option.label}
          </button>
        ))}
      </div>

      <InlineError message={error} />

      {loading ? (
        <Spinner label="Loading your trips" />
      ) : bookings.length === 0 ? (
        <EmptyState
          title="No trips here yet"
          copy="When you reserve a car it will appear here, with documents, receipts, and a live status."
          action={
            <Link className="button" to="/">
              Find a car
            </Link>
          }
        />
      ) : (
        <div className="booking-list">
          {bookings.map((booking) => (
            <article className="booking-row" key={booking.id}>
              <div className="booking-row-art">
                <CarArt
                  category={booking.car.category}
                  label={`${booking.car.make} ${booking.car.model}`}
                />
              </div>

              <div className="booking-row-main">
                <div className="booking-row-top">
                  <span className="eyebrow">{booking.reference}</span>
                  <StatusBadge status={booking.status} />
                </div>
                <h2>
                  {booking.car.make} {booking.car.model}
                </h2>
                <p className="booking-row-dates">
                  {formatDate(booking.start_date)} → {formatDate(booking.end_date)} ·{" "}
                  {booking.pickup_location.city}
                </p>
                {booking.status === "pending" && booking.expires_at && (
                  <p className="booking-row-note">
                    Hold expires {formatDateTime(booking.expires_at)}
                  </p>
                )}
              </div>

              <div className="booking-row-side">
                <strong>{money(booking.total_cents)}</strong>
                <Link className="button button-small button-secondary" to={`/bookings/${booking.id}`}>
                  View trip
                </Link>
              </div>
            </article>
          ))}
        </div>
      )}
    </section>
  );
}
