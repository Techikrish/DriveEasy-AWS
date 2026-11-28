import { useEffect, useRef, useState, type FormEvent } from "react";
import { Link, useNavigate, useParams, useSearchParams } from "react-router-dom";

import { api, ApiError } from "../api";
import { CarArt } from "../components/CarArt";
import { Field } from "../components/Forms";
import { InlineError, Pill, Spinner } from "../components/Ui";
import {
  addDaysISO,
  categoryLabel,
  daysBetween,
  formatDate,
  money,
  titleCase,
  todayISO,
} from "../format";
import type { Car, Location } from "../types";

const EXTRAS = [
  {
    key: "gps",
    label: "GPS navigation",
    price: 500,
    copy: "Offline maps and a dash mount for the whole trip.",
  },
  {
    key: "child_seat",
    label: "Child seat",
    price: 800,
    copy: "Rear-facing or booster, fitted before pick-up.",
  },
  {
    key: "additional_driver",
    label: "Additional driver",
    price: 1200,
    copy: "Share the wheel with a second licensed driver.",
  },
] as const;

type ExtraKey = (typeof EXTRAS)[number]["key"];

function newIdempotencyKey(): string {
  if (typeof crypto !== "undefined" && "randomUUID" in crypto) {
    return crypto.randomUUID();
  }
  return `de-${Date.now()}-${Math.random().toString(16).slice(2)}`;
}

export function CheckoutPage() {
  const { carId } = useParams();
  const [params] = useSearchParams();
  const navigate = useNavigate();

  const start = params.get("start") || addDaysISO(todayISO(), 1);
  const end = params.get("end") || addDaysISO(start, 3);

  const [car, setCar] = useState<Car | null>(null);
  const [locations, setLocations] = useState<Location[]>([]);
  const [pickupId, setPickupId] = useState(params.get("pickup") ?? "");
  const [dropoffId, setDropoffId] = useState(params.get("dropoff") ?? "");
  const [extras, setExtras] = useState<Record<ExtraKey, boolean>>({
    gps: false,
    child_seat: false,
    additional_driver: false,
  });
  const [accepted, setAccepted] = useState(false);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const keyRef = useRef(newIdempotencyKey());

  useEffect(() => {
    if (!carId) return;
    let active = true;
    setLoading(true);

    Promise.all([api.car(carId), api.locations()])
      .then(([carResult, locationResult]) => {
        if (!active) return;
        setCar(carResult);
        setLocations(locationResult);
        setPickupId((current) => current || carResult.location.id);
        setDropoffId((current) => current || carResult.location.id);
      })
      .catch(() => {
        if (active) setError("Could not load this reservation.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [carId]);

  function toggleExtra(key: ExtraKey) {
    keyRef.current = newIdempotencyKey();
    setExtras((current) => ({ ...current, [key]: !current[key] }));
  }

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    if (!car || !pickupId || !dropoffId) return;

    setBusy(true);
    setError(null);

    try {
      const booking = await api.createBooking(
        {
          car_id: car.id,
          pickup_location_id: pickupId,
          dropoff_location_id: dropoffId,
          start_date: start,
          end_date: end,
          extras,
        },
        keyRef.current,
      );
      navigate(`/confirmation/${booking.id}`, { replace: true });
    } catch (caught) {
      if (caught instanceof ApiError) {
        setError(caught.message);
        if (caught.status === 409) {
          keyRef.current = newIdempotencyKey();
        }
      } else {
        setError("Could not start the reservation. Try again.");
      }
      setBusy(false);
    }
  }

  if (loading) {
    return (
      <section className="shell page-section">
        <Spinner label="Preparing checkout" />
      </section>
    );
  }

  if (!car) {
    return (
      <section className="shell page-section narrow">
        <InlineError message={error ?? "Car not found."} />
        <Link className="button button-secondary" to="/">
          Back to search
        </Link>
      </section>
    );
  }

  const days = daysBetween(start, end);
  const extrasPerDay = EXTRAS.filter((extra) => extras[extra.key]).reduce(
    (sum, extra) => sum + extra.price,
    0,
  );
  const extrasCents = extrasPerDay * days;
  const subtotal = car.daily_rate_cents * days + extrasCents;
  const tax = Math.floor((subtotal * 1000 + 5000) / 10000);
  const total = subtotal + tax;

  return (
    <section className="shell page-section checkout-page">
      <div className="breadcrumb">
        <Link to="/">Fleet</Link>
        <span>/</span>
        <Link to={`/cars/${car.id}?start=${start}&end=${end}`}>
          {car.make} {car.model}
        </Link>
        <span>/</span>
        <span>Checkout</span>
      </div>

      <div className="checkout-heading">
        <span className="eyebrow">Step 2 of 3</span>
        <h1>Hold the keys.</h1>
        <p>
          We keep this car for fifteen minutes while you finish. Nothing is charged until you
          confirm.
        </p>
      </div>

      <form className="checkout-grid" onSubmit={handleSubmit}>
        <div className="checkout-main">
          <div className="checkout-card">
            <div className="checkout-card-heading">
              <h2>Your trip</h2>
              <Link className="text-button" to={`/cars/${car.id}?start=${start}&end=${end}`}>
                Change dates
              </Link>
            </div>

            <div className="checkout-trip">
              <div className="checkout-trip-art">
                <CarArt category={car.category} label={`${car.make} ${car.model}`} />
              </div>
              <div className="checkout-trip-copy">
                <span className="eyebrow">
                  {car.year} · {categoryLabel(car.category)}
                </span>
                <h3>
                  {car.make} {car.model}
                </h3>
                <p>
                  {titleCase(car.transmission)} · {car.seats} seats ·{" "}
                  {titleCase(car.fuel_type)}
                </p>
                <div className="trip-dates">
                  <div>
                    <span>Pick-up</span>
                    <strong>{formatDate(start, "long")}</strong>
                  </div>
                  <span className="trip-arrow" aria-hidden="true">
                    →
                  </span>
                  <div>
                    <span>Return</span>
                    <strong>{formatDate(end, "long")}</strong>
                  </div>
                  <Pill tone="muted">
                    {days} {days === 1 ? "day" : "days"}
                  </Pill>
                </div>
              </div>
            </div>

            <div className="field-row checkout-locations">
              <Field label="Pick-up location" htmlFor="checkout-pickup">
                <select
                  id="checkout-pickup"
                  value={pickupId}
                  onChange={(event) => {
                    setPickupId(event.target.value);
                    keyRef.current = newIdempotencyKey();
                  }}
                >
                  {locations.map((location) => (
                    <option key={location.id} value={location.id}>
                      {location.name} — {location.address}
                    </option>
                  ))}
                </select>
              </Field>
              <Field label="Drop-off location" htmlFor="checkout-dropoff">
                <select
                  id="checkout-dropoff"
                  value={dropoffId}
                  onChange={(event) => {
                    setDropoffId(event.target.value);
                    keyRef.current = newIdempotencyKey();
                  }}
                >
                  {locations.map((location) => (
                    <option key={location.id} value={location.id}>
                      {location.name} — {location.address}
                    </option>
                  ))}
                </select>
              </Field>
            </div>
          </div>

          <div className="checkout-card">
            <div className="checkout-card-heading">
              <h2>Add to the drive</h2>
              <span className="muted-copy">Priced per rental day</span>
            </div>
            <div className="extras-grid">
              {EXTRAS.map((extra) => (
                <label
                  key={extra.key}
                  className={`extra-option ${extras[extra.key] ? "selected" : ""}`}
                >
                  <input
                    type="checkbox"
                    checked={extras[extra.key]}
                    onChange={() => toggleExtra(extra.key)}
                  />
                  <span className="extra-option-body">
                    <span className="extra-option-top">
                      <strong>{extra.label}</strong>
                      <span>{money(extra.price)}/day</span>
                    </span>
                    <span className="extra-option-copy">{extra.copy}</span>
                  </span>
                </label>
              ))}
            </div>
          </div>

          <div className="checkout-card">
            <h2>Driver and payment</h2>
            <p className="muted-copy">
              This is a demo. Payments are simulated, and no card details are collected or stored.
              Bring a valid license and a card in the driver's name to the counter.
            </p>
            <label className="check-row">
              <input
                type="checkbox"
                checked={accepted}
                onChange={(event) => setAccepted(event.target.checked)}
                required
              />
              <span>
                I am at least 21, hold a valid driver's license, and accept the rental terms.
              </span>
            </label>
          </div>
        </div>

        <aside className="checkout-summary">
          <span className="eyebrow">Price summary</span>
          <h2>
            {money(car.daily_rate_cents)}
            <small>/ day</small>
          </h2>

          <div className="price-lines">
            <div>
              <span>
                {money(car.daily_rate_cents)} × {days} {days === 1 ? "day" : "days"}
              </span>
              <strong>{money(car.daily_rate_cents * days)}</strong>
            </div>
            {extrasPerDay > 0 && (
              <div>
                <span>Extras × {days}</span>
                <strong>{money(extrasCents)}</strong>
              </div>
            )}
            <div>
              <span>Taxes and fees (10%)</span>
              <strong>{money(tax)}</strong>
            </div>
            <div className="price-total">
              <span>Due at pick-up</span>
              <strong>{money(total)}</strong>
            </div>
          </div>

          <InlineError message={error} />

          <button className="button button-wide" type="submit" disabled={busy || !accepted}>
            {busy ? "Holding the car…" : "Hold this car for 15 minutes"}
          </button>

          <p className="booking-panel-note">
            A pending hold authorizes the total but does not capture it. Cancel any time before
            pick-up for a full release.
          </p>
        </aside>
      </form>
    </section>
  );
}
