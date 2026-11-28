import { Link } from "react-router-dom";

export function NotFoundPage() {
  return (
    <section className="shell page-section not-found">
      <span className="eyebrow">404 · Wrong turn</span>
      <h1>This road does not exist.</h1>
      <p>
        The page you were looking for has moved, or it never left the garage. Head back to the
        fleet and pick a car.
      </p>
      <Link className="button" to="/">
        Back to the fleet
      </Link>
    </section>
  );
}
