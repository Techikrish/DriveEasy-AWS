import { useCallback, useEffect, useState } from "react";
import { Link, useParams } from "react-router-dom";

import { api, ApiError } from "../api";
import { CarArt } from "../components/CarArt";
import { DocumentPanel } from "../components/Documents";
import { InlineError, Spinner, StatusBadge } from "../components/Ui";
import { daysBetween, formatDate, money } from "../format";
import type { BookingDetail } from "../types";

function countdown(expiresAt: string | null, now: number): string | null {
  if (!expiresAt) return null;
  const remaining = new Date(expiresAt).getTime() - now;
  if (remaining <= 0) return "00:00";
  const minutes = Math.floor(remaining / 60_000);
  const seconds = Math.floor((remaining % 60_000) / 1000);
  return `${String(minutes).padStart(2, "0")}:${String(seconds).padStart(2, "0")}`;
}

export function ConfirmationPage() {
  const { bookingId } = useParams();
  const [booking, setBooking] = useState<BookingDetail | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [now, setNow] = useState(() => Date.now());

  const load = useCallback(async () => {
    if (!bookingId) return;
    const result = await api.booking(bookingId);
    setBooking(result);
  }, [bookingId]);

  useEffect(() => {
    let active = true;
    setLoading(true);
    load()
      .catch(() => {
        if (active) setError("Could not load this reservation.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [load]);

  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 1000);
    return () => window.clearInterval(timer);
  }, []);

  async function handleConfirm() {
    if (!booking) return;
    setBusy(true);
    setError(null);
    try {
      const updated = await api.confirmBooking(booking.id);
      setBooking(updated);
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Could not confirm the booking.");
    } finally {
      setBusy(false);
    }
  }

  async function handleCancel() {
    if (!booking) return;
    setBusy(true);
    setError(null);
    try {
      const updated = await api.cancelBooking(booking.id);
      setBooking(updated);
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Could not cancel the booking.");
    } finally {
      setBusy(false);
    }
  }

  if (loading) {
    return (
      <section className="shell page-section">
        <Spinner label="Opening your reservation" />
      </section>
    );
  }

  if (!booking) {
    return (
      <section className="shell page-section narrow">
        <InlineError message={error ?? "Reservation not found."} />
        <Link className="button button-secondary" to="/">
          Back to search
        </Link>
      </section>
    );
  }

  const pending = booking.status === "pending";
  const timer = countdown(booking.expires_at, now);
  const expired = pending && timer === "00:00";
  const days = daysBetween(booking.start_date, booking.end_date);
  const baseCents = booking.daily_rate_cents * days;

  return (
    <section className="shell page-section confirmation-page">
      <div className={`confirmation-hero ${booking.status}`}>
        <div>
          <span className="eyebrow">
            {pending ? "Step 3 of 3 · Hold created" : `Reservation ${booking.reference}`}
          </span>
          <h1>
            {pending && !expired && "The car is yours for fifteen minutes."}
            {pending && expired && "That hold has expired."}
            {booking.status === "confirmed" && "You're booked. The keys are waiting."}
            {booking.status === "cancelled" && "This reservation was cancelled."}
            {booking.status === "active" && "Enjoy the drive."}
            {booking.status === "completed" && "Trip complete. Thanks for driving."}
          </h1>
          <p>
            {pending && !expired && (
              <>
                Confirm before the timer runs out to lock in {formatDate(booking.start_date)} →{" "}
                {formatDate(booking.end_date)}.
              </>
            )}
            {pending && expired && (
              <>The dates have been released. Start a new search to find another car.</>
            )}
            {booking.status === "confirmed" && (
              <>
                Pick up at {booking.pickup_location.name} on {formatDate(booking.start_date, "long")}.
                Bring your license and the payment card used for the hold.
              </>
            )}
            {booking.status === "cancelled" && (
              <>The dates were released and the simulated payment was refunded.</>
            )}
            {booking.status === "active" && (
              <>Return the car by {formatDate(booking.end_date, "long")} at{" "}
                {booking.dropoff_location.name}.
              </>
            )}
            {booking.status === "completed" && (
              <>We hope the road treated you well. Your receipt is below.</>
            )}
          </p>
        </div>
        <div className="confirmation-timer">
          <StatusBadge status={booking.status} />
          {pending && !expired && (
            <>
              <strong>{timer}</strong>
              <span>left to confirm</span>
            </>
          )}
          {booking.status === "confirmed" && (
            <>
              <strong>{booking.reference}</strong>
              <span>booking reference</span>
            </>
          )}
        </div>
      </div>

      <InlineError message={error} />

      <div className="confirmation-grid">
        <div className="confirmation-main">
          <div className="checkout-card">
            <div className="checkout-trip">
              <div className="checkout-trip-art">
                <CarArt
                  category={booking.car.category}
                  label={`${booking.car.make} ${booking.car.model}`}
                />
              </div>
              <div className="checkout-trip-copy">
                <span className="eyebrow">{booking.car.year}</span>
                <h2>
                  {booking.car.make} {booking.car.model}
                </h2>
                <p>{booking.car.location.name}</p>
                <div className="trip-dates">
                  <div>
                    <span>Pick-up</span>
                    <strong>{formatDate(booking.start_date, "long")}</strong>
                  </div>
                  <span className="trip-arrow" aria-hidden="true">
                    →
                  </span>
                  <div>
                    <span>Return</span>
                    <strong>{formatDate(booking.end_date, "long")}</strong>
                  </div>
                </div>
              </div>
            </div>
          </div>

          <div className="checkout-card">
            <h2>Documents</h2>
            <p className="muted-copy">
              Add your license and insurance now. Files are uploaded directly to private storage
              with a short-lived presigned URL.
            </p>
            <DocumentPanel
              bookingId={booking.id}
              documents={booking.documents}
              onChanged={() => {
                load().catch(() => setError("Could not refresh documents."));
              }}
            />
          </div>
        </div>

        <aside className="checkout-summary">
          <span className="eyebrow">Reservation</span>
          <h2>{booking.reference}</h2>

          <div className="price-lines">
            <div>
              <span>
                {money(booking.daily_rate_cents)} × {days} {days === 1 ? "day" : "days"}
              </span>
              <strong>{money(baseCents)}</strong>
            </div>
            {booking.extras_cents > 0 && (
              <div>
                <span>Extras</span>
                <strong>{money(booking.extras_cents)}</strong>
              </div>
            )}
            <div>
              <span>Taxes and fees</span>
              <strong>{money(booking.tax_cents)}</strong>
            </div>
            <div className="price-total">
              <span>Total</span>
              <strong>{money(booking.total_cents)}</strong>
            </div>
          </div>

          {booking.payment && (
            <div className="payment-line">
              <span>Payment</span>
              <StatusBadge status={booking.payment.status} />
            </div>
          )}

          {pending && !expired && (
            <>
              <button
                className="button button-wide"
                type="button"
                onClick={handleConfirm}
                disabled={busy}
              >
                {busy ? "Confirming…" : "Confirm and pay"}
              </button>
              <button
                className="button button-ghost button-wide"
                type="button"
                onClick={handleCancel}
                disabled={busy}
              >
                Release the hold
              </button>
            </>
          )}

          {(!pending || expired) && booking.status !== "cancelled" && (
            <Link className="button button-wide" to={`/bookings/${booking.id}`}>
              View trip details
            </Link>
          )}

          {booking.status === "cancelled" && (
            <Link className="button button-wide" to="/">
              Find another car
            </Link>
          )}

          <p className="booking-panel-note">
            A pending hold authorizes the total but does not capture it. Confirming captures the
            simulated payment.
          </p>
        </aside>
      </div>
    </section>
  );
}
