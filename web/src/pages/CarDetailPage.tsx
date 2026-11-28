import { useEffect, useMemo, useState } from "react";
import { Link, useParams, useSearchParams } from "react-router-dom";

import { api } from "../api";
import { CarArt } from "../components/CarArt";
import { Field } from "../components/Forms";
import { InlineError, Pill, Spinner } from "../components/Ui";
import {
  addDaysISO,
  categoryLabel,
  daysBetween,
  formatDate,
  fuelLabel,
  money,
  titleCase,
  todayISO,
} from "../format";
import type { BlockedPeriod, Car, Location } from "../types";

export function CarDetailPage() {
  const { carId } = useParams();
  const [searchParams] = useSearchParams();

  const start = searchParams.get("start") || addDaysISO(todayISO(), 1);
  const end = searchParams.get("end") || addDaysISO(start, 3);

  const [car, setCar] = useState<Car | null>(null);
  const [locations, setLocations] = useState<Location[]>([]);
  const [blocked, setBlocked] = useState<BlockedPeriod[]>([]);
  const [pickupId, setPickupId] = useState("");
  const [dropoffId, setDropoffId] = useState("");
  const [tripStart, setTripStart] = useState(start);
  const [tripEnd, setTripEnd] = useState(end);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!carId) return;
    let active = true;
    setLoading(true);

    Promise.all([api.car(carId), api.locations(), api.availability(carId, start, end)])
      .then(([carResult, locationResult, availability]) => {
        if (!active) return;
        setCar(carResult);
        setLocations(locationResult);
        setBlocked(availability.blocked);
        setPickupId(carResult.location.id);
        setDropoffId(carResult.location.id);
      })
      .catch(() => {
        if (active) setError("Could not load this car.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [carId, start, end]);

  const conflict = useMemo(
    () => blocked.some((period) => period.start_date < tripEnd && period.end_date > tripStart),
    [blocked, tripStart, tripEnd],
  );

  const days = daysBetween(tripStart, tripEnd);
  const subtotal = car ? car.daily_rate_cents * days : 0;
  const tax = Math.floor((subtotal * 1000 + 5000) / 10000);

  if (loading) {
    return (
      <section className="shell page-section">
        <Spinner label="Opening the car" />
      </section>
    );
  }

  if (error || !car) {
    return (
      <section className="shell page-section">
        <InlineError message={error ?? "Car not found"} />
        <Link className="button button-secondary" to="/">
          Back to search
        </Link>
      </section>
    );
  }

  const checkoutParams = new URLSearchParams({
    start: tripStart,
    end: tripEnd,
    pickup: pickupId,
    dropoff: dropoffId,
  });

  return (
    <section className="shell page-section car-detail-page">
      <div className="breadcrumb">
        <Link to="/">Fleet</Link>
        <span>/</span>
        <span>
          {car.make} {car.model}
        </span>
      </div>

      <div className="car-detail-grid">
        <div className="car-detail-main">
          <div className="car-detail-art">
            <CarArt category={car.category} label={`${car.year} ${car.make} ${car.model}`} />
            <div className="car-detail-art-badges">
              <Pill tone="light">{categoryLabel(car.category)}</Pill>
              <Pill tone="light">{car.location.city}</Pill>
            </div>
          </div>

          <div className="car-detail-heading">
            <div>
              <span className="eyebrow">
                {car.year} · {car.location.name}
              </span>
              <h1>
                {car.make} {car.model}
              </h1>
            </div>
            <div className="car-detail-price">
              <strong>{money(car.daily_rate_cents)}</strong>
              <span>per day</span>
            </div>
          </div>

          <p className="car-detail-description">{car.description}</p>

          <div className="spec-grid">
            <div>
              <span>Seats</span>
              <strong>{car.seats}</strong>
            </div>
            <div>
              <span>Transmission</span>
              <strong>{titleCase(car.transmission)}</strong>
            </div>
            <div>
              <span>Fuel</span>
              <strong>{fuelLabel(car.fuel_type)}</strong>
            </div>
            <div>
              <span>Category</span>
              <strong>{categoryLabel(car.category)}</strong>
            </div>
            <div>
              <span>Pick-up</span>
              <strong>{car.location.city}</strong>
            </div>
            <div>
              <span>Status</span>
              <strong>{titleCase(car.status)}</strong>
            </div>
          </div>

          <div className="detail-policy">
            <h2>Before you book</h2>
            <ul>
              <li>Bring a valid driver's license and a payment card in the driver's name.</li>
              <li>Fuel is full-to-full. Electric cars leave with at least 80% charge.</li>
              <li>Free cancellation until the hold is confirmed; after that, contact the fleet desk.</li>
              <li>Rentals are limited to 30 days and must be at least one day long.</li>
            </ul>
          </div>

          {blocked.length > 0 && (
            <div className="availability-note">
              <h2>Already reserved</h2>
              <p>These windows are blocked by bookings or maintenance:</p>
              <ul>
                {blocked.slice(0, 6).map((period, index) => (
                  <li key={`${period.start_date}-${index}`}>
                    {formatDate(period.start_date)} → {formatDate(period.end_date)}
                    <span>{period.kind}</span>
                  </li>
                ))}
              </ul>
            </div>
          )}
        </div>

        <aside className="booking-panel">
          <span className="eyebrow">Reserve this car</span>
          <h2>Build your trip</h2>

          <form className="stack-form" onSubmit={(event) => event.preventDefault()}>
            <Field label="Pick-up location" htmlFor="detail-pickup">
              <select
                id="detail-pickup"
                value={pickupId}
                onChange={(event) => setPickupId(event.target.value)}
              >
                {locations.map((location) => (
                  <option key={location.id} value={location.id}>
                    {location.name}
                  </option>
                ))}
              </select>
            </Field>

            <Field label="Drop-off location" htmlFor="detail-dropoff">
              <select
                id="detail-dropoff"
                value={dropoffId}
                onChange={(event) => setDropoffId(event.target.value)}
              >
                {locations.map((location) => (
                  <option key={location.id} value={location.id}>
                    {location.name}
                  </option>
                ))}
              </select>
            </Field>

            <div className="field-row">
              <Field label="Pick-up" htmlFor="detail-start">
                <input
                  id="detail-start"
                  type="date"
                  value={tripStart}
                  min={todayISO()}
                  onChange={(event) => {
                    setTripStart(event.target.value);
                    if (event.target.value >= tripEnd) {
                      setTripEnd(addDaysISO(event.target.value, 1));
                    }
                  }}
                />
              </Field>
              <Field label="Return" htmlFor="detail-end">
                <input
                  id="detail-end"
                  type="date"
                  value={tripEnd}
                  min={addDaysISO(tripStart, 1)}
                  onChange={(event) => setTripEnd(event.target.value)}
                />
              </Field>
            </div>
          </form>

          <div className="price-lines">
            <div>
              <span>
                {money(car.daily_rate_cents)} × {days} {days === 1 ? "day" : "days"}
              </span>
              <strong>{money(subtotal)}</strong>
            </div>
            <div>
              <span>Taxes and fees</span>
              <strong>{money(tax)}</strong>
            </div>
            <div className="price-total">
              <span>Total</span>
              <strong>{money(subtotal + tax)}</strong>
            </div>
          </div>

          {conflict ? (
            <div className="inline-error" role="alert">
              Those dates overlap an existing reservation. Choose another window.
            </div>
          ) : null}

          <Link
            className={`button button-wide ${conflict ? "button-disabled" : ""}`}
            to={conflict ? "#" : `/checkout/${car.id}?${checkoutParams.toString()}`}
            aria-disabled={conflict}
            onClick={(event) => {
              if (conflict) event.preventDefault();
            }}
          >
            Continue to checkout
          </Link>

          <p className="booking-panel-note">
            You will get a 15-minute hold. No card is charged in this demo.
          </p>
        </aside>
      </div>
    </section>
  );
}
