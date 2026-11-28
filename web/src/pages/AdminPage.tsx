import { useCallback, useEffect, useMemo, useState, type FormEvent } from "react";
import { Link } from "react-router-dom";

import { api, ApiError } from "../api";
import { useAuth } from "../auth";
import { CarArt } from "../components/CarArt";
import { Field, Modal } from "../components/Forms";
import { EmptyState, InlineError, Spinner, StatusBadge } from "../components/Ui";
import {
  addDaysISO,
  categoryLabel,
  formatDate,
  money,
  titleCase,
  todayISO,
} from "../format";
import type {
  BookingStatus,
  BookingSummary,
  Car,
  CarCategory,
  CarStatus,
  FuelType,
  Location,
  Transmission,
} from "../types";

const CATEGORIES: CarCategory[] = ["economy", "compact", "suv", "luxury", "van"];
const TRANSMISSIONS: Transmission[] = ["automatic", "manual"];
const FUELS: FuelType[] = ["gasoline", "hybrid", "electric", "diesel"];
const CAR_STATUSES: CarStatus[] = ["available", "maintenance", "retired"];

const NEXT_STATUS: Partial<Record<BookingStatus, BookingStatus[]>> = {
  pending: ["confirmed"],
  confirmed: ["active", "completed"],
  active: ["completed"],
};

const STATUS_VERB: Partial<Record<BookingStatus, string>> = {
  confirmed: "Confirm",
  active: "Start",
  completed: "Complete",
};

function CarEditor({
  car,
  locations,
  onClose,
  onSaved,
}: {
  car: Car | null;
  locations: Location[];
  onClose: () => void;
  onSaved: (message: string) => void;
}) {
  const editing = Boolean(car);
  const [locationId, setLocationId] = useState(car?.location.id ?? locations[0]?.id ?? "");
  const [make, setMake] = useState(car?.make ?? "");
  const [model, setModel] = useState(car?.model ?? "");
  const [year, setYear] = useState(String(car?.year ?? new Date().getFullYear()));
  const [category, setCategory] = useState<CarCategory>(car?.category ?? "economy");
  const [transmission, setTransmission] = useState<Transmission>(
    car?.transmission ?? "automatic",
  );
  const [fuel, setFuel] = useState<FuelType>(car?.fuel_type ?? "gasoline");
  const [seats, setSeats] = useState(String(car?.seats ?? 5));
  const [rate, setRate] = useState(car ? (car.daily_rate_cents / 100).toFixed(0) : "79");
  const [status, setStatus] = useState<CarStatus>(car?.status ?? "available");
  const [description, setDescription] = useState(car?.description ?? "");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError(null);

    const payload = {
      make: make.trim(),
      model: model.trim(),
      year: Number(year),
      category,
      transmission,
      fuel_type: fuel,
      seats: Number(seats),
      daily_rate_cents: Math.round(Number(rate) * 100),
      description: description.trim() || null,
    };

    try {
      if (car) {
        await api.adminUpdateCar(car.id, { ...payload, status });
        onSaved(`${car.make} ${car.model} updated.`);
      } else {
        await api.adminCreateCar({ ...payload, location_id: locationId });
        onSaved(`${payload.make} ${payload.model} added to the fleet.`);
      }
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Could not save the car.");
      setBusy(false);
    }
  }

  return (
    <Modal open title={editing ? "Edit car" : "Add a car"} onClose={onClose} wide>
      <form className="stack-form" onSubmit={handleSubmit}>
        <div className="field-row">
          <Field label="Make" htmlFor="car-make">
            <input
              id="car-make"
              value={make}
              onChange={(event) => setMake(event.target.value)}
              required
            />
          </Field>
          <Field label="Model" htmlFor="car-model">
            <input
              id="car-model"
              value={model}
              onChange={(event) => setModel(event.target.value)}
              required
            />
          </Field>
        </div>

        <div className="field-row field-row-three">
          <Field label="Year" htmlFor="car-year">
            <input
              id="car-year"
              type="number"
              min={1990}
              max={2100}
              value={year}
              onChange={(event) => setYear(event.target.value)}
              required
            />
          </Field>
          <Field label="Seats" htmlFor="car-seats">
            <input
              id="car-seats"
              type="number"
              min={2}
              max={9}
              value={seats}
              onChange={(event) => setSeats(event.target.value)}
              required
            />
          </Field>
          <Field label="Daily rate (USD)" htmlFor="car-rate">
            <input
              id="car-rate"
              type="number"
              min={1}
              step={1}
              value={rate}
              onChange={(event) => setRate(event.target.value)}
              required
            />
          </Field>
        </div>

        <div className="field-row field-row-three">
          <Field label="Category" htmlFor="car-category">
            <select
              id="car-category"
              value={category}
              onChange={(event) => setCategory(event.target.value as CarCategory)}
            >
              {CATEGORIES.map((value) => (
                <option key={value} value={value}>
                  {categoryLabel(value)}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Transmission" htmlFor="car-transmission">
            <select
              id="car-transmission"
              value={transmission}
              onChange={(event) => setTransmission(event.target.value as Transmission)}
            >
              {TRANSMISSIONS.map((value) => (
                <option key={value} value={value}>
                  {titleCase(value)}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Fuel" htmlFor="car-fuel">
            <select
              id="car-fuel"
              value={fuel}
              onChange={(event) => setFuel(event.target.value as FuelType)}
            >
              {FUELS.map((value) => (
                <option key={value} value={value}>
                  {titleCase(value)}
                </option>
              ))}
            </select>
          </Field>
        </div>

        {!editing && (
          <Field label="Home location" htmlFor="car-location">
            <select
              id="car-location"
              value={locationId}
              onChange={(event) => setLocationId(event.target.value)}
              required
            >
              {locations.map((location) => (
                <option key={location.id} value={location.id}>
                  {location.name}
                </option>
              ))}
            </select>
          </Field>
        )}

        {editing && (
          <Field label="Fleet status" htmlFor="car-status">
            <select
              id="car-status"
              value={status}
              onChange={(event) => setStatus(event.target.value as CarStatus)}
            >
              {CAR_STATUSES.map((value) => (
                <option key={value} value={value}>
                  {titleCase(value)}
                </option>
              ))}
            </select>
          </Field>
        )}

        <Field label="Description" htmlFor="car-description">
          <textarea
            id="car-description"
            rows={3}
            value={description}
            onChange={(event) => setDescription(event.target.value)}
            placeholder="What makes this car worth the keys?"
          />
        </Field>

        <InlineError message={error} />

        <div className="modal-actions">
          <button className="button button-ghost" type="button" onClick={onClose}>
            Cancel
          </button>
          <button className="button" type="submit" disabled={busy}>
            {busy ? "Saving…" : editing ? "Save changes" : "Add to fleet"}
          </button>
        </div>
      </form>
    </Modal>
  );
}

function MaintenanceEditor({
  car,
  onClose,
  onSaved,
}: {
  car: Car;
  onClose: () => void;
  onSaved: (message: string) => void;
}) {
  const [start, setStart] = useState(addDaysISO(todayISO(), 1));
  const [end, setEnd] = useState(addDaysISO(todayISO(), 3));
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function handleSubmit(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api.adminMaintenance(car.id, {
        start_date: start,
        end_date: end,
        reason: reason.trim() || undefined,
      });
      onSaved(`${car.make} ${car.model} blocked for maintenance.`);
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Could not create the block.");
      setBusy(false);
    }
  }

  return (
    <Modal open title={`Maintenance · ${car.make} ${car.model}`} onClose={onClose}>
      <form className="stack-form" onSubmit={handleSubmit}>
        <p className="muted-copy">
          Maintenance blocks share the same exclusion constraint as bookings, so the car cannot be
          reserved while it is in the shop.
        </p>
        <div className="field-row">
          <Field label="Start" htmlFor="maintenance-start">
            <input
              id="maintenance-start"
              type="date"
              value={start}
              min={todayISO()}
              onChange={(event) => {
                setStart(event.target.value);
                if (event.target.value >= end) setEnd(event.target.value);
              }}
              required
            />
          </Field>
          <Field label="End" htmlFor="maintenance-end">
            <input
              id="maintenance-end"
              type="date"
              value={end}
              min={start}
              onChange={(event) => setEnd(event.target.value)}
              required
            />
          </Field>
        </div>
        <Field label="Reason" htmlFor="maintenance-reason" hint="Visible to the fleet desk.">
          <input
            id="maintenance-reason"
            value={reason}
            onChange={(event) => setReason(event.target.value)}
            placeholder="Brake service, tire rotation…"
          />
        </Field>
        <InlineError message={error} />
        <div className="modal-actions">
          <button className="button button-ghost" type="button" onClick={onClose}>
            Cancel
          </button>
          <button className="button" type="submit" disabled={busy}>
            {busy ? "Blocking…" : "Block these dates"}
          </button>
        </div>
      </form>
    </Modal>
  );
}

export function AdminPage() {
  const { user } = useAuth();
  const canManage = user?.role === "admin";

  const [tab, setTab] = useState<"fleet" | "bookings">("fleet");
  const [cars, setCars] = useState<Car[]>([]);
  const [bookings, setBookings] = useState<BookingSummary[]>([]);
  const [locations, setLocations] = useState<Location[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const [editorOpen, setEditorOpen] = useState(false);
  const [editingCar, setEditingCar] = useState<Car | null>(null);
  const [maintenanceCar, setMaintenanceCar] = useState<Car | null>(null);

  const load = useCallback(async () => {
    const [carResult, bookingResult, locationResult] = await Promise.all([
      api.adminCars(),
      api.adminBookings(),
      api.locations(),
    ]);
    setCars(carResult.items);
    setBookings(bookingResult.items);
    setLocations(locationResult);
  }, []);

  useEffect(() => {
    let active = true;
    setLoading(true);
    load()
      .catch(() => {
        if (active) setError("Could not load the fleet desk.");
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
  }, [load]);

  const stats = useMemo(
    () => ({
      cars: cars.length,
      available: cars.filter((car) => car.status === "available").length,
      holds: bookings.filter((booking) => booking.status === "pending").length,
      onRoad: bookings.filter((booking) => booking.status === "active").length,
    }),
    [cars, bookings],
  );

  async function advance(booking: BookingSummary, status: BookingStatus) {
    setBusyId(booking.id);
    setError(null);
    try {
      await api.updateBooking(booking.id, { status });
      setNotice(`${booking.reference} moved to ${status}.`);
      await load();
    } catch (caught) {
      setError(caught instanceof ApiError ? caught.message : "Could not update the booking.");
    } finally {
      setBusyId(null);
    }
  }

  function saved(message: string) {
    setEditorOpen(false);
    setEditingCar(null);
    setMaintenanceCar(null);
    setNotice(message);
    load().catch(() => setError("Saved, but the desk could not refresh."));
  }

  return (
    <section className="shell page-section admin-page">
      <div className="page-heading">
        <div>
          <span className="eyebrow">Fleet desk</span>
          <h1>Operations</h1>
          <p>Inventory, maintenance windows, and every reservation in one place.</p>
        </div>
        {canManage && (
          <button
            className="button"
            type="button"
            onClick={() => {
              setEditingCar(null);
              setEditorOpen(true);
            }}
          >
            Add a car
          </button>
        )}
      </div>

      <div className="stat-row">
        <div className="stat-card">
          <span>Fleet</span>
          <strong>{stats.cars}</strong>
          <small>{stats.available} available</small>
        </div>
        <div className="stat-card">
          <span>Active holds</span>
          <strong>{stats.holds}</strong>
          <small>awaiting confirmation</small>
        </div>
        <div className="stat-card">
          <span>On the road</span>
          <strong>{stats.onRoad}</strong>
          <small>cars with customers</small>
        </div>
        <div className="stat-card">
          <span>Reservations</span>
          <strong>{bookings.length}</strong>
          <small>all time</small>
        </div>
      </div>

      <div className="filter-tabs" role="tablist" aria-label="Fleet desk views">
        <button
          type="button"
          role="tab"
          aria-selected={tab === "fleet"}
          className={tab === "fleet" ? "active" : ""}
          onClick={() => setTab("fleet")}
        >
          Fleet
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={tab === "bookings"}
          className={tab === "bookings" ? "active" : ""}
          onClick={() => setTab("bookings")}
        >
          Reservations
        </button>
      </div>

      <InlineError message={error} />
      {notice && <p className="inline-notice">{notice}</p>}

      {loading ? (
        <Spinner label="Opening the fleet desk" />
      ) : tab === "fleet" ? (
        cars.length === 0 ? (
          <EmptyState
            title="The fleet is empty"
            copy="Add the first car to start taking reservations."
          />
        ) : (
          <div className="table-card">
            <table className="data-table">
              <thead>
                <tr>
                  <th>Car</th>
                  <th>Location</th>
                  <th>Category</th>
                  <th>Rate</th>
                  <th>Status</th>
                  <th aria-label="Actions" />
                </tr>
              </thead>
              <tbody>
                {cars.map((car) => (
                  <tr key={car.id}>
                    <td>
                      <div className="table-car">
                        <div className="table-car-art">
                          <CarArt category={car.category} label={`${car.make} ${car.model}`} />
                        </div>
                        <div>
                          <strong>
                            {car.make} {car.model}
                          </strong>
                          <span>
                            {car.year} · {car.seats} seats · {titleCase(car.transmission)}
                          </span>
                        </div>
                      </div>
                    </td>
                    <td>{car.location.city}</td>
                    <td>{categoryLabel(car.category)}</td>
                    <td>{money(car.daily_rate_cents)}</td>
                    <td>
                      <StatusBadge status={car.status} />
                    </td>
                    <td>
                      {canManage ? (
                        <div className="table-actions">
                          <button
                            className="text-button"
                            type="button"
                            onClick={() => {
                              setEditingCar(car);
                              setEditorOpen(true);
                            }}
                          >
                            Edit
                          </button>
                          <button
                            className="text-button"
                            type="button"
                            onClick={() => setMaintenanceCar(car)}
                          >
                            Maintenance
                          </button>
                        </div>
                      ) : (
                        <span className="muted-copy">View only</span>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )
      ) : bookings.length === 0 ? (
        <EmptyState
          title="No reservations yet"
          copy="Customer holds and confirmed trips will show up here."
        />
      ) : (
        <div className="table-card">
          <table className="data-table">
            <thead>
              <tr>
                <th>Reference</th>
                <th>Car</th>
                <th>Dates</th>
                <th>Total</th>
                <th>Status</th>
                <th aria-label="Actions" />
              </tr>
            </thead>
            <tbody>
              {bookings.map((booking) => (
                <tr key={booking.id}>
                  <td>
                    <Link className="table-link" to={`/bookings/${booking.id}`}>
                      {booking.reference}
                    </Link>
                    <span className="table-sub">customer {booking.customer_id.slice(0, 8)}</span>
                  </td>
                  <td>
                    <strong>
                      {booking.car.make} {booking.car.model}
                    </strong>
                    <span className="table-sub">{booking.pickup_location.city}</span>
                  </td>
                  <td>
                    {formatDate(booking.start_date)}
                    <span className="table-sub">→ {formatDate(booking.end_date)}</span>
                  </td>
                  <td>{money(booking.total_cents)}</td>
                  <td>
                    <StatusBadge status={booking.status} />
                  </td>
                  <td>
                    <div className="table-actions">
                      {(NEXT_STATUS[booking.status] ?? []).map((status) => (
                        <button
                          key={status}
                          className="text-button"
                          type="button"
                          disabled={busyId === booking.id}
                          onClick={() => advance(booking, status)}
                        >
                          {STATUS_VERB[status] ?? status}
                        </button>
                      ))}
                      <Link className="text-button" to={`/bookings/${booking.id}`}>
                        Open
                      </Link>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {editorOpen && (
        <CarEditor
          car={editingCar}
          locations={locations}
          onClose={() => {
            setEditorOpen(false);
            setEditingCar(null);
          }}
          onSaved={saved}
        />
      )}

      {maintenanceCar && (
        <MaintenanceEditor
          car={maintenanceCar}
          onClose={() => setMaintenanceCar(null)}
          onSaved={saved}
        />
      )}
    </section>
  );
}
