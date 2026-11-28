import fs from "node:fs";
import path from "node:path";

import { expect, test, type Page } from "@playwright/test";

const SHOTS = path.resolve(process.cwd(), "../docs/assets/screenshots");
fs.mkdirSync(SHOTS, { recursive: true });

function isoPlus(days: number): string {
  const date = new Date();
  date.setDate(date.getDate() + days);
  return date.toISOString().slice(0, 10);
}

async function shot(page: Page, name: string) {
  await page.screenshot({ path: path.join(SHOTS, name), animations: "disabled" });
}

async function signIn(page: Page, role: "Customer" | "Staff" | "Admin") {
  await page.goto("/login");
  await page.getByRole("button", { name: role, exact: true }).click();
  await page.locator('form button[type="submit"]').click();
  await expect(
    page.getByRole("navigation", { name: "Main" }).getByRole("link", { name: "My trips" }),
  ).toBeVisible();
}

test.describe("public journey", () => {
  test("home, search, and car detail render", async ({ page }) => {
    await page.goto("/");
    await expect(page.getByRole("heading", { level: 1 })).toContainText("The open road");
    await expect(page.locator(".car-card").first()).toBeVisible();
    await shot(page, "01-home.png");

    await page.locator(".car-card h3 a").first().click();
    await expect(page.getByRole("heading", { level: 1 })).toBeVisible();
    await expect(page.locator(".booking-panel")).toBeVisible();
    await shot(page, "03-car-detail.png");

    await page.getByRole("link", { name: "Find a car" }).click();
    await page.locator("#search-location").selectOption({ label: "San Francisco — San Francisco" });
    await page.getByRole("button", { name: "Search", exact: true }).click();
    await expect(page.locator(".car-card").first()).toBeVisible();
    await page.locator(".results-section").scrollIntoViewIfNeeded();
    await shot(page, "02-search-results.png");
  });

  test("mobile home stays usable", async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto("/");
    await expect(page.getByRole("heading", { level: 1 })).toBeVisible();
    await expect(page.locator(".search-panel")).toBeVisible();
    await shot(page, "11-mobile-home.png");
  });
});

test.describe("customer journey", () => {
  test("hold, confirm, inspect, and cancel a booking", async ({ page }) => {
    await signIn(page, "Customer");

    await page.getByRole("link", { name: "Find a car" }).click();
    await page.locator(".car-card h3 a").first().click();

    const offset = 90 + Math.floor(Math.random() * 240);
    const start = isoPlus(offset);
    const end = isoPlus(offset + 3);
    await page.fill("#detail-start", start);
    await page.fill("#detail-end", end);
    await page.getByRole("link", { name: "Continue to checkout" }).click();

    await expect(page.getByRole("heading", { name: "Hold the keys." })).toBeVisible();
    await page.locator(".check-row input").check();
    await page.evaluate(() => window.scrollTo(0, 0));
    await shot(page, "04-checkout.png");

    await page.getByRole("button", { name: /Hold this car/ }).click();
    await expect(page.getByRole("heading", { level: 1 })).toContainText("fifteen minutes");
    await expect(page.locator(".confirmation-timer strong")).toContainText(":");
    await shot(page, "05-hold-confirmation.png");

    await page.getByRole("button", { name: "Confirm and pay" }).click();
    await expect(page.getByRole("heading", { level: 1 })).toContainText("You're booked");
    await shot(page, "06-booking-confirmed.png");

    await page.getByRole("link", { name: "View trip details" }).click();
    await expect(page.locator(".status-badge").first()).toContainText("Confirmed");
    await shot(page, "08-trip-detail.png");

    await page
      .getByRole("navigation", { name: "Main" })
      .getByRole("link", { name: "My trips" })
      .click();
    await expect(page.locator(".booking-row").first()).toBeVisible();
    await shot(page, "07-my-trips.png");

    page.on("dialog", (dialog) => dialog.accept());
    await page.locator(".booking-row").first().getByRole("link", { name: "View trip" }).click();
    await page.getByRole("button", { name: "Cancel booking" }).click();
    await expect(page.locator(".status-badge").first()).toContainText("Cancelled");
  });
});

test.describe("fleet desk", () => {
  test("admin sees inventory controls and reservations", async ({ page }) => {
    await signIn(page, "Admin");
    await page.getByRole("link", { name: "Fleet desk" }).click();

    await expect(page.getByRole("heading", { name: "Operations" })).toBeVisible();
    await expect(page.locator(".data-table tbody tr").first()).toBeVisible();
    await expect(page.getByRole("button", { name: "Add a car" })).toBeVisible();
    await expect(page.getByRole("button", { name: "Edit", exact: true }).first()).toBeVisible();
    await shot(page, "09-admin-fleet.png");

    await page.getByRole("tab", { name: "Reservations" }).click();
    await expect(page.locator(".data-table tbody tr").first()).toBeVisible();
    await shot(page, "10-admin-reservations.png");
  });
});
