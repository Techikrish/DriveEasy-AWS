import type {
  BookingCreatePayload,
  BookingDetail,
  BookingListResponse,
  Car,
  CarAvailability,
  CarCreatePayload,
  CarListResponse,
  DocumentDownload,
  DocumentType,
  Location,
  PresignResponse,
  TokenResponse,
  User,
} from "./types";

const API_BASE = (import.meta.env.VITE_API_BASE_URL ?? "").replace(/\/$/, "");
const TOKEN_KEY = "driveeasy.token";

export class ApiError extends Error {
  status: number;
  code: string;
  details: unknown;

  constructor(message: string, status: number, code = "request_failed", details: unknown = null) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
    this.details = details;
  }
}

export const tokenStore = {
  get: () => localStorage.getItem(TOKEN_KEY),
  set: (token: string) => localStorage.setItem(TOKEN_KEY, token),
  clear: () => localStorage.removeItem(TOKEN_KEY),
};

function query(params: Record<string, string | number | undefined | null>): string {
  const search = new URLSearchParams();
  for (const [key, value] of Object.entries(params)) {
    if (value !== undefined && value !== null && value !== "") {
      search.set(key, String(value));
    }
  }
  const text = search.toString();
  return text ? `?${text}` : "";
}

async function request<T>(
  path: string,
  options: RequestInit = {},
  authenticated = true,
): Promise<T> {
  const headers = new Headers(options.headers);
  const token = tokenStore.get();

  if (authenticated && token) {
    headers.set("Authorization", `Bearer ${token}`);
  }

  if (options.body && !(options.body instanceof FormData) && !headers.has("Content-Type")) {
    headers.set("Content-Type", "application/json");
  }

  const response = await fetch(`${API_BASE}${path}`, { ...options, headers });

  if (response.status === 204) {
    return undefined as T;
  }

  const text = await response.text();
  const payload = text ? JSON.parse(text) : null;

  if (!response.ok) {
    const error = payload?.error;
    throw new ApiError(
      error?.message ?? `Request failed with status ${response.status}`,
      response.status,
      error?.code ?? "request_failed",
      error?.details ?? null,
    );
  }

  return payload as T;
}

export const api = {
  login(email: string, password: string) {
    return request<TokenResponse>(
      "/api/v1/auth/login",
      { method: "POST", body: JSON.stringify({ email, password }) },
      false,
    );
  },

  register(payload: {
    email: string;
    password: string;
    full_name: string;
    phone?: string;
  }) {
    return request<TokenResponse>(
      "/api/v1/auth/register",
      { method: "POST", body: JSON.stringify(payload) },
      false,
    );
  },

  me() {
    return request<User>("/api/v1/auth/me");
  },

  locations() {
    return request<Location[]>("/api/v1/locations", {}, false);
  },

  cars(params: {
    location_id?: string;
    category?: string;
    seats_min?: number;
    start_date?: string;
    end_date?: string;
    page?: number;
    page_size?: number;
  }) {
    return request<CarListResponse>(`/api/v1/cars${query(params)}`, {}, false);
  },

  car(id: string) {
    return request<Car>(`/api/v1/cars/${id}`, {}, false);
  },

  availability(id: string, startDate?: string, endDate?: string) {
    return request<CarAvailability>(
      `/api/v1/cars/${id}/availability${query({
        start_date: startDate,
        end_date: endDate,
      })}`,
      {},
      false,
    );
  },

  createBooking(payload: BookingCreatePayload, idempotencyKey: string) {
    return request<BookingDetail>("/api/v1/bookings", {
      method: "POST",
      headers: { "Idempotency-Key": idempotencyKey },
      body: JSON.stringify(payload),
    });
  },

  confirmBooking(id: string) {
    return request<BookingDetail>(`/api/v1/bookings/${id}/confirm`, { method: "POST" });
  },

  bookings(status?: string) {
    return request<BookingListResponse>(`/api/v1/bookings${query({ status })}`);
  },

  booking(id: string) {
    return request<BookingDetail>(`/api/v1/bookings/${id}`);
  },

  cancelBooking(id: string) {
    return request<BookingDetail>(`/api/v1/bookings/${id}/cancel`, { method: "POST" });
  },

  updateBooking(
    id: string,
    payload: {
      start_date?: string;
      end_date?: string;
      extras?: Record<string, boolean>;
      status?: string;
    },
  ) {
    return request<BookingDetail>(`/api/v1/bookings/${id}`, {
      method: "PATCH",
      body: JSON.stringify(payload),
    });
  },

  async presignDocument(
    bookingId: string,
    payload: { doc_type: DocumentType; filename: string; content_type: string; size_bytes: number },
  ) {
    return request<PresignResponse>(`/api/v1/bookings/${bookingId}/documents/presign`, {
      method: "POST",
      body: JSON.stringify(payload),
    });
  },

  confirmDocument(bookingId: string, documentId: string) {
    return request<{ id: string; status: string }>(
      `/api/v1/bookings/${bookingId}/documents/${documentId}/confirm`,
      { method: "POST" },
    );
  },

  downloadDocument(bookingId: string, documentId: string) {
    return request<DocumentDownload>(
      `/api/v1/bookings/${bookingId}/documents/${documentId}/download`,
    );
  },

  adminCars() {
    return request<CarListResponse>("/api/v1/admin/cars?page_size=100");
  },

  adminCreateCar(payload: CarCreatePayload) {
    return request<Car>("/api/v1/admin/cars", {
      method: "POST",
      body: JSON.stringify(payload),
    });
  },

  adminUpdateCar(id: string, payload: Partial<CarCreatePayload> & { status?: string }) {
    return request<Car>(`/api/v1/admin/cars/${id}`, {
      method: "PATCH",
      body: JSON.stringify(payload),
    });
  },

  adminMaintenance(id: string, payload: { start_date: string; end_date: string; reason?: string }) {
    return request<{ start_date: string; end_date: string; kind: string }>(
      `/api/v1/admin/cars/${id}/maintenance`,
      { method: "POST", body: JSON.stringify(payload) },
    );
  },

  adminBookings() {
    return request<BookingListResponse>("/api/v1/admin/bookings?page_size=100");
  },

  adminVerifyDocument(documentId: string, status: "verified" | "rejected", note?: string) {
    return request<{ id: string; status: string }>(
      `/api/v1/admin/documents/${documentId}/verify`,
      { method: "PATCH", body: JSON.stringify({ status, note }) },
    );
  },
};

export async function uploadToPresignedPost(
  presign: PresignResponse,
  file: File,
): Promise<void> {
  const form = new FormData();
  for (const [key, value] of Object.entries(presign.fields)) {
    form.append(key, value);
  }
  form.append("file", file);

  const response = await fetch(presign.upload_url, { method: "POST", body: form });
  if (!response.ok) {
    throw new ApiError("The file upload failed", response.status, "upload_failed");
  }
}
