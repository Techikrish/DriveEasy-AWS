import { Link } from "react-router-dom";

import { money } from "../format";
import type { Car } from "../types";
import { CarArt } from "./CarArt";
import { Pill } from "./Ui";

export function CarCard({
  car,
  startDate,
  endDate,
}: {
  car: Car;
  startDate?: string;
  endDate?: string;
}) {
  const search = new URLSearchParams();
  if (startDate) search.set("start", startDate);
  if (endDate) search.set("end", endDate);
  const suffix = search.toString() ? `?${search.toString()}` : "";

  return (
    <article className="car-card">
      <Link to={`/cars/${car.id}${suffix}`} className="car-card-art" aria-label={`View ${car.make} ${car.model}`}>
        <CarArt category={car.category} label={`${car.year} ${car.make} ${car.model}`} />
        <span className="car-card-price">
          {money(car.daily_rate_cents)}
          <small>/ day</small>
        </span>
      </Link>

      <div className="car-card-body">
        <div className="car-card-topline">
          <Pill tone="muted">{car.category}</Pill>
          <span className="car-card-location">{car.location.city}</span>
        </div>
        <h3>
          <Link to={`/cars/${car.id}${suffix}`}>
            {car.make} {car.model}
          </Link>
        </h3>
        <p className="car-card-meta">
          {car.year} · {car.seats} seats · {car.transmission} · {car.fuel_type}
        </p>
        <p className="car-card-description">{car.description}</p>
      </div>
    </article>
  );
}
