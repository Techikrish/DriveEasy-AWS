from enum import StrEnum

from sqlalchemy import Enum as SAEnum


def enum_column(enum_cls: type[StrEnum], name: str, length: int = 32) -> SAEnum:
    """Store enums as VARCHAR + CHECK constraints instead of Postgres ENUM types.

    Native Postgres enums are awkward to evolve in migrations. This keeps the
    database portable and the migrations boring, while Pydantic still exposes a
    strict enum at the API boundary.
    """
    return SAEnum(
        enum_cls,
        native_enum=False,
        length=length,
        name=name,
        values_callable=lambda members: [member.value for member in members],
        create_constraint=True,
        validate_strings=True,
    )
