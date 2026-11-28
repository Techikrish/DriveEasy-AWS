import { useEffect, useState, type FormEvent } from "react";
import { useSearchParams } from "react-router-dom";

import { api } from "../api";
import { CarArt } from "../components/CarArt";
import { CarCard } from "../components/CarCard";
import { Field } from "../components/Forms";
import { EmptyState, InlineError, Spinner } from "../components/Ui";
import { addDaysISO, formatDate, todayISO } from "../format";
import type { Car, Location } from "../types";

const categories = [
  { value: "", label: "Any category" },
  { value: "economy", label: "Economy" },
  { value: "compact", label: "Compact" },
  { value: "suv", label: "SUV" },
  { value: "luxury", label: "Luxury" },
  { value: "van", label: "Van" },
];

export function SearchPage() {
  const [searchParams, setSearchParams] = useSearchParams();

  const initialStart = searchParams.get("start") || addDaysISO(todayISO(), 1);
  const initialEnd = searchParams.get("end") || addDaysISO(initialStart, 3);

  const [locations, setLocations] = useState<Location[]>([]);
  const [locationId, setLocationId] = useState(searchParams.get("location") ?? "");
  const [startDate, setStartDate] = useState(initialStart);
  const [endDate, setEndDate] = useState(initialEnd);
  const [category, setCategory] = useState(searchParams.get("category") ?? "");
  const [seats, setSeats] = useState(searchParams.get("seats") ?? "");

  const [cars, setCars] = useState<Car[]>([]);
  const [total, setTotal] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    api
      .locations()
      .then((result) => {
        if (active) setLocations(result);
      })
      .catch(() => {
        if (active) setError("Could not load rental locations.");
      });
    return () => {
      active = false;
    };
  }, []);

  const queryKey = searchParams.toString();

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError(null);

    api
      .cars({
        location_id: searchParams.get("location") || undefined,
        category: searchParams.get("category") || undefined,
        seats_min: searchParams.get("seats") ? Number(searchParams.get("seats")) : undefined,
        start_date: searchParams.get("start") || undefined,
        end_date: searchParams.get("end") || undefined,
        page_size: 24,
      })
      .then((result) => {
        if (!active) return;
        setCars(result.items);
        setTotal(result.total);
      })
      .catch(() => {
        if (active) setError("Could not load the fleet. Check that the API is running.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });

    return () => {
      active = false;
    };
  }, [queryKey, searchParams]);

  function handleSearch(event: FormEvent) {
    event.preventDefault();
    const next = new URLSearchParams();

    if (locationId) next.set("location", locationId);
    if (category) next.set("category", category);
    if (seats) next.set("seats", seats);

    const safeEnd = endDate <= startDate ? addDaysISO(startDate, 1) : endDate;
    if (startDate) next.set("start", startDate);
    if (safeEnd) next.set("end", safeEnd);

    setSearchParams(next);
  }

  const selectedLocation = locations.find((location) => location.id === searchParams.get("location"));
  const activeStart = searchParams.get("start") || "";
  const activeEnd = searchParams.get("end") || "";
  const headline = selectedLocation ? `Cars in ${selectedLocation.city}` : "The whole fleet";

  return (
    <>
      <section className="hero">
        <div className="shell hero-grid">
          <div className="hero-copy">
            <span className="eyebrow">Car rental, without the queue</span>
            <h1>
              The open road,
              <br />
              booked in minutes.
            </h1>
            <p>
              Pick a city, choose your dates, and hold the keys for fifteen minutes while you
              finish checkout. No counters. No double-booking.
            </p>
            <div className="hero-facts">
              <div>
                <strong>15 min</strong>
                <span>date hold</span>
              </div>
              <div>
                <strong>3 cities</strong>
                <span>one-way friendly</span>
              </div>
              <div>
                <strong>12 cars</strong>
                <span>economy to luxury</span>
              </div>
            </div>
          </div>

          <div className="hero-visual">
            <CarArt category="suv" className="hero-art" label="An SUV parked on a coastal road" />
            <div className="hero-ticket">
              <span className="hero-ticket-dot" aria-hidden="true" />
              <div>
                <small>Reserved for you</small>
                <strong>15:00 minutes</strong>
              </div>
              <span className="hero-ticket-ref">DE-HOLD</span>
            </div>
          </div>
        </div>
      </section>

      <section className="shell search-section" aria-label="Search the fleet">
        <form className="search-panel" onSubmit={handleSearch}>
          <Field label="Pick-up location" htmlFor="search-location">
            <select
              id="search-location"
              value={locationId}
              onChange={(event) => setLocationId(event.target.value)}
            >
              <option value="">All locations</option>
              {locations.map((location) => (
                <option key={location.id} value={location.id}>
                  {location.city} — {location.name.replace("DriveEasy ", "")}
                </option>
              ))}
            </select>
          </Field>

          <Field label="Pick-up date" htmlFor="search-start">
            <input
              id="search-start"
              type="date"
              value={startDate}
              min={todayISO()}
              onChange={(event) => setStartDate(event.target.value)}
              required
            />
          </Field>

          <Field label="Return date" htmlFor="search-end">
            <input
              id="search-end"
              type="date"
              value={endDate}
              min={startDate}
              onChange={(event) => setEndDate(event.target.value)}
              required
            />
          </Field>

          <Field label="Category" htmlFor="search-category">
            <select
              id="search-category"
              value={category}
              onChange={(event) => setCategory(event.target.value)}
            >
              {categories.map((option) => (
                <option key={option.value} value={option.value}>
                  {option.label}
                </option>
              ))}
            </select>
          </Field>

          <Field label="Seats" htmlFor="search-seats">
            <select
              id="search-seats"
              value={seats}
              onChange={(event) => setSeats(event.target.value)}
            >
              <option value="">Any</option>
              <option value="4">4+</option>
              <option value="5">5+</option>
              <option value="7">7+</option>
              <option value="9">9</option>
            </select>
          </Field>

          <button className="button search-submit" type="submit">
            Search
          </button>
        </form>
      </section>

      <section className="shell results-section">
        <div className="results-header">
          <div>
            <span className="eyebrow">Available now</span>
            <h2>{headline}</h2>
            <p>
              {activeStart && activeEnd
                ? `${formatDate(activeStart)} → ${formatDate(activeEnd)} · ${total} ${
                    total === 1 ? "car" : "cars"
                  }`
                : `${total} ${total === 1 ? "car" : "cars"} in the fleet`}
            </p>
          </div>
          <div className="results-note">
            <span className="results-note-mark" aria-hidden="true">
              ✓
            </span>
            Availability checked against live bookings
          </div>
        </div>

        <InlineError message={error} />

        {loading ? (
          <Spinner label="Checking availability" />
        ) : cars.length === 0 ? (
          <EmptyState
            title="No cars match those dates"
            copy="Try a different city, a wider date range, or another category. The fleet changes often."
            action={
              <button
                className="button button-secondary"
                type="button"
                onClick={() => setSearchParams({})}
              >
                Clear filters
              </button>
            }
          />
        ) : (
          <div className="car-grid">
            {cars.map((car) => (
              <CarCard
                key={car.id}
                car={car}
                startDate={activeStart}
                endDate={activeEnd}
              />
            ))}
          </div>
        )}
      </section>

      <section className="shell how-section">
        <div className="section-heading">
          <div>
            <span className="eyebrow">How it works</span>
            <h2>Three steps, one road.</h2>
          </div>
        </div>
        <div className="how-grid">
          <article>
            <span className="how-number">01</span>
            <h3>Search the real fleet</h3>
            <p>
              Dates are checked against a PostgreSQL exclusion constraint, not a cached list.
              If a car is free, it is actually free.
            </p>
          </article>
          <article>
            <span className="how-number">02</span>
            <h3>Hold it for fifteen minutes</h3>
            <p>
              Your booking gets a temporary hold and an idempotency key. Refresh, retry, or lose
              signal — you will not create a duplicate.
            </p>
          </article>
          <article>
            <span className="how-number">03</span>
            <h3>Pick up and go</h3>
            <p>
              Upload your license before you arrive. The fleet desk verifies it, and the keys are
              waiting.
            </p>
          </article>
        </div>
      </section>
    </>
  );
}
