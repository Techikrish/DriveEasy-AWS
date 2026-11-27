"""Seed local development data. Safe to run more than once."""

from __future__ import annotations

from sqlalchemy import select

from app.core.security import hash_password
from app.db.session import SessionLocal
from app.domain.enums import CarCategory, CarStatus, FuelType, Transmission, UserRole
from app.models import Car, Location, User

LOCATIONS = [
    {
        "name": "DriveEasy San Francisco",
        "city": "San Francisco",
        "address": "450 Mission Street, San Francisco, CA 94105",
        "timezone": "America/Los_Angeles",
    },
    {
        "name": "DriveEasy Los Angeles",
        "city": "Los Angeles",
        "address": "6801 Hollywood Boulevard, Los Angeles, CA 90028",
        "timezone": "America/Los_Angeles",
    },
    {
        "name": "DriveEasy Seattle",
        "city": "Seattle",
        "address": "1500 4th Avenue, Seattle, WA 98101",
        "timezone": "America/Los_Angeles",
    },
]

USERS = [
    {
        "email": "customer@driveeasy.dev",
        "password": "Customer123!",
        "full_name": "Casey Customer",
        "phone": "+1-415-555-0101",
        "role": UserRole.CUSTOMER,
    },
    {
        "email": "staff@driveeasy.dev",
        "password": "Staff123!",
        "full_name": "Sam Staff",
        "phone": "+1-415-555-0102",
        "role": UserRole.STAFF,
    },
    {
        "email": "admin@driveeasy.dev",
        "password": "Admin123!",
        "full_name": "Avery Admin",
        "phone": "+1-415-555-0103",
        "role": UserRole.ADMIN,
    },
]

# (city, make, model, year, category, transmission, fuel, seats, daily_rate_cents)
CARS = [
    ("San Francisco", "Toyota", "Corolla", 2023, CarCategory.ECONOMY,
     Transmission.AUTOMATIC, FuelType.GASOLINE, 5, 4900),
    ("San Francisco", "Honda", "Civic", 2024, CarCategory.COMPACT,
     Transmission.AUTOMATIC, FuelType.HYBRID, 5, 5900),
    ("San Francisco", "Tesla", "Model 3", 2024, CarCategory.LUXURY,
     Transmission.AUTOMATIC, FuelType.ELECTRIC, 5, 11900),
    ("San Francisco", "Subaru", "Outback", 2023, CarCategory.SUV,
     Transmission.AUTOMATIC, FuelType.GASOLINE, 5, 7900),
    ("Los Angeles", "Toyota", "RAV4", 2024, CarCategory.SUV,
     Transmission.AUTOMATIC, FuelType.HYBRID, 5, 8900),
    ("Los Angeles", "Ford", "Mustang", 2023, CarCategory.LUXURY,
     Transmission.AUTOMATIC, FuelType.GASOLINE, 4, 13900),
    ("Los Angeles", "Kia", "Forte", 2023, CarCategory.ECONOMY,
     Transmission.AUTOMATIC, FuelType.GASOLINE, 5, 4500),
    ("Los Angeles", "Chrysler", "Pacifica", 2024, CarCategory.VAN,
     Transmission.AUTOMATIC, FuelType.HYBRID, 7, 10900),
    ("Seattle", "Volvo", "XC60", 2024, CarCategory.SUV,
     Transmission.AUTOMATIC, FuelType.HYBRID, 5, 9900),
    ("Seattle", "Mazda", "Mazda3", 2023, CarCategory.COMPACT,
     Transmission.MANUAL, FuelType.GASOLINE, 5, 5200),
    ("Seattle", "Nissan", "Leaf", 2023, CarCategory.ECONOMY,
     Transmission.AUTOMATIC, FuelType.ELECTRIC, 5, 5400),
    ("Seattle", "Mercedes-Benz", "Sprinter", 2024, CarCategory.VAN,
     Transmission.AUTOMATIC, FuelType.DIESEL, 9, 14900),
]

DESCRIPTIONS = {
    "Corolla": "The dependable choice. Great fuel economy and easy city parking.",
    "Civic": "A comfortable hybrid with room for five and a big trunk.",
    "Model 3": "All-electric, quiet, and quick. Includes a charging cable.",
    "Outback": "All-wheel drive and cargo space for a weekend out of town.",
    "RAV4": "A hybrid SUV that handles city traffic and mountain roads.",
    "Mustang": "Drop the top, take the coast road. A proper weekend car.",
    "Forte": "Simple, efficient, and the lowest daily rate in the fleet.",
    "Pacifica": "Seven seats, sliding doors, and room for everyone's luggage.",
    "XC60": "Scandinavian comfort with all-wheel drive and hybrid economy.",
    "Mazda3": "A manual gearbox for drivers who still like to shift.",
    "Leaf": "A compact EV for short trips around the city.",
    "Sprinter": "Nine seats and a high roof for group trips.",
}


def main() -> None:
    with SessionLocal() as db:
        locations: dict[str, Location] = {}
        for data in LOCATIONS:
            location = db.scalar(select(Location).where(Location.name == data["name"]))
            if location is None:
                location = Location(**data)
                db.add(location)
                db.flush()
                print(f"created location: {location.name}")
            locations[location.city] = location

        for data in USERS:
            user = db.scalar(select(User).where(User.email == data["email"]))
            if user is None:
                user = User(
                    email=data["email"],
                    password_hash=hash_password(data["password"]),
                    full_name=data["full_name"],
                    phone=data["phone"],
                    role=data["role"],
                )
                db.add(user)
                print(f"created user: {user.email} ({user.role.value})")

        created_cars = 0
        for (
            city,
            make,
            model,
            year,
            category,
            transmission,
            fuel_type,
            seats,
            rate,
        ) in CARS:
            location = locations[city]
            car = db.scalar(
                select(Car).where(
                    Car.location_id == location.id,
                    Car.make == make,
                    Car.model == model,
                    Car.year == year,
                )
            )
            if car is None:
                car = Car(
                    location_id=location.id,
                    make=make,
                    model=model,
                    year=year,
                    category=category,
                    transmission=transmission,
                    fuel_type=fuel_type,
                    seats=seats,
                    daily_rate_cents=rate,
                    status=CarStatus.AVAILABLE,
                    description=DESCRIPTIONS.get(model),
                )
                db.add(car)
                created_cars += 1

        db.commit()
        print(f"created {created_cars} cars")
        print("Seed complete.")


if __name__ == "__main__":
    main()
