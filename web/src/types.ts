export type UserRole = "customer" | "staff" | "admin";

export type CarCategory = "economy" | "compact" | "suv" | "luxury" | "van";
export type Transmission = "automatic" | "manual";
export type FuelType = "gasoline" | "hybrid" | "electric" | "diesel";
export type CarStatus = "available" | "maintenance" | "retired";

export type BookingStatus =
  | "pending"
  | "confirmed"
  | "active"
  | "completed"
  | "cancelled"
  | "expired";

export type DocumentType = "driver_license" | "insurance" | "contract";
export type DocumentStatus = "pending" | "uploaded" | "verified" | "rejected";
export type PaymentStatus = "authorized" | "captured" | "refunded" | "failed";

export interface User {
  id: string;
  email: string;
  full_name: string;
  phone: string | null;
  role: UserRole;
  is_active: boolean;
  created_at: string;
}

export interface Location {
  id: string;
  name: string;
  city: string;
  address: string;
  timezone: string;
}

export interface CarImage {
  id: string;
  s3_key: string;
  alt_text: string | null;
  sort_order: number;
  url: string;
}

export interface Car {
  id: string;
  make: string;
  model: string;
  year: number;
  category: CarCategory;
  transmission: Transmission;
  fuel_type: FuelType;
  seats: number;
  daily_rate_cents: number;
  status: CarStatus;
  description: string | null;
  location: Location;
  images: CarImage[];
  image_url: string | null;
}

export interface CarListResponse {
  items: Car[];
  total: number;
  page: number;
  page_size: number;
}

export interface BlockedPeriod {
  start_date: string;
  end_date: string;
  kind: "booking" | "maintenance";
}

export interface CarAvailability {
  car_id: string;
  blocked: BlockedPeriod[];
}

export interface Payment {
  id: string;
  amount_cents: number;
  currency: string;
  status: PaymentStatus;
  provider: string;
  provider_ref: string | null;
  created_at: string;
}

export interface BookingDocument {
  id: string;
  doc_type: DocumentType;
  filename: string;
  content_type: string;
  size_bytes: number;
  status: DocumentStatus;
  created_at: string;
}

export interface HistoryEntry {
  id: string;
  actor_id: string | null;
  action: string;
  field: string | null;
  old_value: string | null;
  new_value: string | null;
  note: string | null;
  created_at: string;
}

export interface BookingSummary {
  id: string;
  reference: string;
  status: BookingStatus;
  customer_id: string;
  car: Car;
  pickup_location: Location;
  dropoff_location: Location;
  start_date: string;
  end_date: string;
  total_cents: number;
  currency: string;
  expires_at: string | null;
  created_at: string;
}

export interface BookingDetail extends BookingSummary {
  daily_rate_cents: number;
  extras: Record<string, boolean>;
  extras_cents: number;
  tax_cents: number;
  payment: Payment | null;
  documents: BookingDocument[];
  history: HistoryEntry[];
}

export interface BookingListResponse {
  items: BookingSummary[];
  total: number;
  page: number;
  page_size: number;
}

export interface TokenResponse {
  access_token: string;
  token_type: string;
  expires_in: number;
  user: User;
}

export interface PresignResponse {
  document_id?: string;
  upload_url: string;
  fields: Record<string, string>;
  expires_in: number;
  s3_key: string;
}

export interface DocumentDownload {
  download_url: string;
  expires_in: number;
}

export interface BookingCreatePayload {
  car_id: string;
  pickup_location_id: string;
  dropoff_location_id: string;
  start_date: string;
  end_date: string;
  extras: Record<string, boolean>;
}

export interface CarCreatePayload {
  location_id: string;
  make: string;
  model: string;
  year: number;
  category: CarCategory;
  transmission: Transmission;
  fuel_type: FuelType;
  seats: number;
  daily_rate_cents: number;
  description: string | null;
}
