SHELL := /bin/bash
VENV := .venv
PY := $(VENV)/bin/python
PIP := $(VENV)/bin/pip

.PHONY: help install up down logs wait-db migrate seed api test lint fmt check clean reset

help:
	@echo "DriveEasy local development"
	@echo ""
	@echo "  make install   Create .venv and install dependencies"
	@echo "  make up        Start Postgres + object storage and create buckets"
	@echo "  make migrate   Run database migrations"
	@echo "  make seed      Create demo users, locations and cars"
	@echo "  make api       Run the FastAPI server on :8000"
	@echo "  make test      Run the test suite"
	@echo "  make check     Lint + test"
	@echo "  make reset     Recreate the local database from scratch"
	@echo "  make down      Stop local services"

$(VENV)/bin/python:
	python3 -m venv $(VENV)
	$(PIP) install --upgrade pip
	$(PIP) install -e ".[dev]"

install: $(VENV)/bin/python

up: install
	docker compose up -d db s3
	@echo "Waiting for Postgres..."
	@until docker compose exec -T db pg_isready -U driveeasy -d driveeasy >/dev/null 2>&1; do sleep 1; done
	$(PY) scripts/ensure_buckets.py
	@echo "Postgres and object storage are ready."

down:
	docker compose down

logs:
	docker compose logs -f --tail=100

migrate: install up
	$(VENV)/bin/alembic upgrade head

seed: install up
	$(PY) scripts/seed.py

api: install
	$(VENV)/bin/uvicorn app.main:app --reload --host 0.0.0.0 --port 8000

test: install up
	$(VENV)/bin/pytest

lint: install
	$(VENV)/bin/ruff check app tests scripts

fmt: install
	$(VENV)/bin/ruff format app tests scripts
	$(VENV)/bin/ruff check --fix app tests scripts

check: lint test

clean:
	rm -rf .pytest_cache .ruff_cache htmlcov .coverage

reset:
	docker compose down -v
	$(MAKE) migrate seed
