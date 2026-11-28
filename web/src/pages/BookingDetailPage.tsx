import { useCallback, useEffect, useState, type FormEvent } from "react";
import { Link, useParams } from "react-router-dom";

import { api, ApiError } from "../api";
import { useAuth } from "../auth";
import { CarArt } from "../components/CarArt";
import { DocumentPanel } from "../components/Documents";
import { Field, Modal } from "../components/Forms";
import { InlineError, Spinner, StatusBadge } from "../components/Ui";
import { daysBetween, formatDate, formatDateTime, money, titleCase } from "../format";
import type { BookingDetail, BookingStatus } from "../types";

const NEXT_STATUS: Partial<Record<BookingStatus, BookingStatus[]>> = {
  pending: ["confirmed"],
  confirmed: ["active", "completed"],
  active: ["completed"],
};

const STATUS_VERB: Partial<Record<BookingStatus, string>> = {
  confirmed: "Confirm",
  active: "Start trip",
  completed: "Complete trip",
};

export function BookingDetailPage() {
  const { bookingId } = useParams();
  const { user } = useAuth();
  const [booking, setBooking] = useState<BookingDetail | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const [dateModal, setDateModal] = useState(false);
  const [newStart, setNewStart] = useState("");
  const [newEnd, setNewEnd] = useState("");
  const [dateError, setDateError] = useState<string | null>(null);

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
        if (active) setError("Could not load this trip.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [load]);

  function openDateModal() {
    if (!booking) return;
    setNewStart(booking.start_date);
    setNewEnd(booking.end_date);
    setDateError(null);
    setDateModal(true);
  }

  async function handleDateChange(event: FormEvent) {
    event.preventDefault();
    if (!booking) return;
    setBusy(true);
    setDateError(null);
    try {
      const updated = await api.updateBooking(booking.id, {
        start_date: newStart,
        end_date: newEnd,
      });
      setBooking(updated);
      setDateModal(false);
      setNotice("Dates updated. The availability block moved with them.");
    } catch (caught) {
      setDateError(caught instanceof ApiError ? caught.message : "Could not change the dates.");
    } finally {
      setBusy(false);
    }
  }

  async function handleConfirm() {
    if (!booking) return;
    setBusy(true);
    setError(null);
    try {
      setBooking(await api.confirmBooking(booking.id));
      setNotice("Booking confirmed and payment captured.");
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Could not confirm the booking.");
    } finally {
      setBusy(false);
    }
  }

  async function handleCancel() {
    if (!booking) return;
    if (!window.confirm("Cancel this booking and release the dates?")) return;
    setBusy(true);
    setError(null);
    try {
      setBooking(await api.cancelBooking(booking.id));
      setNotice("Booking cancelled and the dates released.");
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Could not cancel the booking.");
    } finally {
      setBusy(false);
    }
  }

  async function handleStatus(status: BookingStatus) {
    if (!booking) return;
    setBusy(true);
    setError(null);
    try {
      setBooking(await api.updateBooking(booking.id, { status }));
      setNotice(`Booking moved to ${status}.`);
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Could not update the status.");
    } finally {
      setBusy(false);
    }
  }

  if (loading) {
    return (
      <section className="shell page-section">
        <Spinner label="Loading your trip" />
      </section>
    );
  }

  if (!booking) {
    return (
      <section className="shell page-section narrow">
        <InlineError message={error ?? "Trip not found."} />
        <Link className="button button-secondary" to="/bookings">
          Back to my trips
        </Link>
      </section>
    );
  }

  const staff = user?.role === "staff" || user?.role === "admin";
  const editable = booking.status === "pending" || booking.status === "confirmed";
  const cancellable = !["cancelled", "completed", "expired"].includes(booking.status);
  const days = daysBetween(booking.start_date, booking.end_date);
  const baseCents = booking.daily_rate_cents * days;
  const nextStatuses = NEXT_STATUS[booking.status] ?? [];

  return (
    <section className="shell page-section trip-page">
      <div className="breadcrumb">
        <Link to="/bookings">My trips</Link>
        <span>/</span>
        <span>{booking.reference}</span>
      </div>

      <div className="page-heading trip-heading">
        <div>
          <span className="eyebrow">{booking.reference}</span>
          <h1>
            {booking.car.make} {booking.car.model}
          </h1>
          <p>
            {formatDate(booking.start_date, "long")} → {formatDate(booking.end_date, "long")} ·{" "}
            {days} {days === 1 ? "day" : "days"}
          </p>
        </div>
        <StatusBadge status={booking.status} />
      </div>

      <InlineError message={error} />
      {notice && <p className="inline-notice">{notice}</p>}

      <div className="trip-grid">
        <div className="trip-main">
          <div className="trip-art-card">
            <CarArt
              category={booking.car.category}
              label={`${booking.car.make} ${booking.car.model}`}
            />
          </div>

          <div className="checkout-card">
            <h2>Itinerary</h2>
            <div className="itinerary-grid">
              <div>
                <span className="eyebrow">Pick-up</span>
                <strong>{booking.pickup_location.name}</strong>
                <span>{booking.pickup_location.address}</span>
                <span>{formatDate(booking.start_date, "long")}</span>
              </div>
              <div>
                <span className="eyebrow">Drop-off</span>
                <strong>{booking.dropoff_location.name}</strong>
                <span>{booking.dropoff_location.address}</span>
                <span>{formatDate(booking.end_date, "long")}</span>
              </div>
              <div>
                <span className="eyebrow">Vehicle</span>
                <strong>
                  {booking.car.year} {booking.car.make} {booking.car.model}
                </strong>
                <span>
                  {titleCase(booking.car.transmission)} · {booking.car.seats} seats ·{" "}
                  {titleCase(booking.car.fuel_type)}
                </span>
                <span>{booking.car.location.name}</span>
              </div>
            </div>
          </div>

          <div className="checkout-card">
            <div className="checkout-card-heading">
              <h2>Documents</h2>
              <span className="muted-copy">
                {booking.documents.length} {booking.documents.length === 1 ? "file" : "files"}
              </span>
            </div>
            <DocumentPanel
              bookingId={booking.id}
              documents={booking.documents}
              canVerify={staff}
              onChanged={() => {
                load().catch(() => setError("Could not refresh documents."));
              }}
            />
          </div>

          <div className="checkout-card">
            <h2>Activity</h2>
            <ol className="history-list">
              {booking.history.length === 0 ? (
                <li className="muted-copy">No activity yet.</li>
              ) : (
                booking.history.map((entry) => (
                  <li key={entry.id}>
                    <span className="history-dot" aria-hidden="true" />
                    <div>
                      <strong>{titleCase(entry.action)}</strong>
                      {entry.field && (
                        <span>
                          {" "}
                          {entry.field}: {entry.old_value ?? "—"} → {entry.new_value ?? "—"}
                        </span>
                      )}
                      {entry.note && <p>{entry.note}</p>}
                      <time>{formatDateTime(entry.created_at)}</time>
                    </div>
                  </li>
                ))
              )}
            </ol>
          </div>
        </div>

        <aside className="trip-side">
          <div className="checkout-summary">
            <span className="eyebrow">Receipt</span>
            <h2>{money(booking.total_cents)}</h2>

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
                <span>Payment · {booking.payment.provider}</span>
                <StatusBadge status={booking.payment.status} />
              </div>
            )}

            {booking.status === "pending" && (
              <>
                <button
                  className="button button-wide"
                  type="button"
                  onClick={handleConfirm}
                  disabled={busy}
                >
                  {busy ? "Working…" : "Confirm and pay"}
                </button>
                {booking.expires_at && (
                  <p className="booking-panel-note">
                    Hold expires {formatDateTime(booking.expires_at)}.
                  </p>
                )}
              </>
            )}

            {editable && (
              <button
                className="button button-secondary button-wide"
                type="button"
                onClick={openDateModal}
                disabled={busy}
              >
                Change dates
              </button>
            )}

            {staff &&
              nextStatuses.map((status) => (
                <button
                  key={status}
                  className="button button-secondary button-wide"
                  type="button"
                  onClick={() => handleStatus(status)}
                  disabled={busy}
                >
                  {STATUS_VERB[status] ?? status}
                </button>
              ))}

            {cancellable && (
              <button
                className="button button-ghost button-wide text-danger"
                type="button"
                onClick={handleCancel}
                disabled={busy}
              >
                Cancel booking
              </button>
            )}
          </div>

          <div className="trip-help">
            <span className="eyebrow">Need a hand?</span>
            <p>
              The fleet desk can extend a trip, swap a car, or check a document. Call the number
              on your confirmation email.
            </p>
          </div>
        </aside>
      </div>

      <Modal open={dateModal} title="Change your dates" onClose={() => setDateModal(false)}>
        <form className="stack-form" onSubmit={handleDateChange}>
          <div className="field-row">
            <Field label="Pick-up" htmlFor="change-start">
              <input
                id="change-start"
                type="date"
                value={newStart}
                onChange={(event) => {
                  setNewStart(event.target.value);
                  if (event.target.value >= newEnd) {
                    setNewEnd(event.target.value);
                  }
                }}
                required
              />
            </Field>
            <Field label="Return" htmlFor="change-end">
              <input
                id="change-end"
                type="date"
                value={newEnd}
                min={newStart}
                onChange={(event) => setNewEnd(event.target.value)}
                required
              />
            </Field>
          </div>
          <p className="muted-copy">
            The database moves the availability block in the same transaction. If another booking
            already owns the new window, the change is rejected.
          </p>
          <InlineError message={dateError} />
          <div className="modal-actions">
            <button
              className="button button-ghost"
              type="button"
              onClick={() => setDateModal(false)}
            >
              Keep current dates
            </button>
            <button className="button" type="submit" disabled={busy}>
              {busy ? "Moving…" : "Move the reservation"}
            </button>
          </div>
        </form>
      </Modal>
    </section>
  );
}
