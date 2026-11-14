import { expect, test } from "@playwright/test";

// Needs the backend on :8000 with an Administrator created by `python -m app.cli create-admin`.
// Pass that account with E2E_PHONE and E2E_PASSWORD. The spec edits the agency profile of the database it runs against,
// so run it against a development or test database, never a production one.
const PHONE = process.env.E2E_PHONE;
const PASSWORD = process.env.E2E_PASSWORD;

test("protected pages send an anonymous visitor to sign-in, and there is no registration", async ({ page }) => {
  await page.goto("/products");
  await expect(page).toHaveURL(/sign-in/);
  await page.goto("/onboarding");
  await expect(page).toHaveURL(/sign-in/);
  await expect(page.getByText(/register/i)).toHaveCount(0);
});

test("a wrong password is refused without saying which part was wrong", async ({ page }) => {
  await page.goto("/sign-in");
  await page.getByLabel("Phone number or email").fill("9000000001");
  await page.getByLabel("Password").fill("not-the-password");
  await page.getByRole("button", { name: "Sign in" }).click();
  await expect(page.getByText("Invalid phone/email or password")).toBeVisible();
});

test.describe("administrator", () => {
  test.skip(!PHONE || !PASSWORD, "set E2E_PHONE and E2E_PASSWORD for an existing administrator");

  test("sign in, set up the agency profile, see the catalogue, sign out", async ({ page }, info) => {
    await page.goto("/sign-in");
    await page.getByLabel("Phone number or email").fill(PHONE!);
    await page.getByLabel("Password").fill(PASSWORD!);
    await page.getByRole("button", { name: "Sign in" }).click();
    await expect(page.getByRole("heading", { name: /Welcome/ })).toBeVisible();
    await page.screenshot({ path: info.outputPath("dashboard.png") });

    await page.getByRole("link", { name: "Agency profile" }).click();
    await page.getByLabel("Legal business name").fill("Test Legal Name");
    await page.getByLabel("Display name").fill("Test Agency");
    await page.getByLabel("Address line 1").fill("1 Test Street");
    await page.getByLabel("City", { exact: true }).fill("Test City");
    await page.getByLabel("State").fill("Tamil Nadu");
    await page.getByLabel("Postal code").fill("600001");
    await page.getByLabel("Phone").fill("9000000000");
    await page.getByLabel("Email").fill("agency@example.com");
    await page.getByLabel("Invoice prefix").fill("SRS");
    await page.getByRole("button", { name: "Save profile" }).click();
    await expect(page.getByText("Saved.")).toBeVisible();
    await page.reload();
    await expect(page.getByLabel("Display name")).toHaveValue("Test Agency");  // loaded from the database, not built into the app
    await expect(page.getByText("Test Agency ·")).toBeVisible();               // and shown in the header

    await page.getByRole("link", { name: "Agency logo" }).click();
    await expect(page.getByText("No logo uploaded yet.")).toBeVisible();

    await page.getByRole("link", { name: "Products" }).click();
    await expect(page.getByText("No approved products yet.")).toBeVisible();
    await page.screenshot({ path: info.outputPath("products.png") });

    await page.getByRole("link", { name: "Sign out" }).click();
    await expect(page).toHaveURL(/sign-in/);
    await page.goto("/");
    await expect(page).toHaveURL(/sign-in/);
  });
});
