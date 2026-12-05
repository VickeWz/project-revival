import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ signUp: vi.fn(), signIn: vi.fn() }));
vi.mock("@/hooks/useAuth", () => ({ useAuth: () => mocks }));
vi.mock("@/integrations/supabase/client", () => ({ supabase: { auth: {} } }));
vi.mock("sonner", () => ({ toast: { error: vi.fn(), success: vi.fn() } }));
import Login from "@/screens/Login";

beforeEach(() => vi.clearAllMocks());
afterEach(cleanup);

it.each([
  Object.assign(new Error("Rejected"), { code: "weak_password" }),
  new Error("Password is known to be weak and easy to guess, please choose a different one."),
])("preserves the registration and allows a retry after password rejection", async (error) => {
  mocks.signUp.mockResolvedValueOnce({ error }).mockResolvedValueOnce({ error: null, needsConfirmation: true });
  render(<Login />);
  fireEvent.click(screen.getByRole("button", { name: /Jag är förälder/ }));
  fireEvent.change(screen.getByLabelText("Namn"), { target: { value: "Test" } });
  fireEvent.change(screen.getByLabelText("E-post"), { target: { value: "signup-check@example.com" } });
  fireEvent.change(screen.getByLabelText("Lösenord"), { target: { value: "rejected-fixture" } });
  fireEvent.click(screen.getByRole("button", { name: /^Skapa konto$/ }));
  await screen.findByRole("alert");
  expect(screen.getByLabelText("E-post")).toHaveValue("signup-check@example.com");
  expect(screen.getByRole("button", { name: /^Skapa konto$/ })).toBeEnabled();
  fireEvent.change(screen.getByLabelText("Lösenord"), { target: { value: "replacement-fixture" } });
  fireEvent.click(screen.getByRole("button", { name: /^Skapa konto$/ }));
  await waitFor(() => expect(screen.queryByRole("alert")).not.toBeInTheDocument());
  expect(mocks.signUp).toHaveBeenLastCalledWith("signup-check@example.com", "replacement-fixture", "Test", "parent");
  expect(await screen.findByRole("heading", { name: "Välkommen tillbaka" })).toBeInTheDocument();
});

it("lets an existing account switch to sign-in without another signup attempt", async () => {
  mocks.signUp.mockResolvedValueOnce({ error: Object.assign(new Error("User already registered"), { code: "user_already_exists" }) });
  render(<Login />);
  fireEvent.click(screen.getByRole("button", { name: /Jag är förälder/ }));
  fireEvent.change(screen.getByLabelText("Namn"), { target: { value: "Test" } });
  fireEvent.change(screen.getByLabelText("E-post"), { target: { value: "existing-check@example.com" } });
  fireEvent.change(screen.getByLabelText("Lösenord"), { target: { value: "test-fixture" } });
  fireEvent.click(screen.getByRole("button", { name: /^Skapa konto$/ }));
  await screen.findByRole("alert");
  fireEvent.click(screen.getByRole("button", { name: /^Logga in$/ }));
  expect(screen.getByLabelText("E-post")).toHaveValue("existing-check@example.com");
  expect(screen.getByRole("button", { name: "Glömt lösenordet?" })).toBeEnabled();
  expect(mocks.signUp).toHaveBeenCalledTimes(1);
});