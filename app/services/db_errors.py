from sqlalchemy.exc import IntegrityError


def sqlstate(exc: IntegrityError) -> str | None:
    """Return the Postgres SQLSTATE for a wrapped DBAPI error."""
    return getattr(exc.orig, "sqlstate", None) or getattr(exc.orig, "pgcode", None)


def constraint_name(exc: IntegrityError) -> str | None:
    """Return the constraint that rejected the write, when Postgres exposes it."""
    diag = getattr(exc.orig, "diag", None)
    return getattr(diag, "constraint_name", None)
