# Diagrams

Ten views of the same system. The Mermaid sources are in `diagrams/` at the repository root, so you can edit them and rebuild the site.

---

## 1. System context

Where the pieces live and which path each hostname takes.

```mermaid
flowchart LR
    User[Customer browser] -->|app.example.com| CF[CloudFront]
    CF -->|OAC| WebS3[(S3 web bucket)]
    User -->|api.example.com| R53[Route 53]
    R53 --> WAF[AWS WAF]
    WAF --> ALB[Application Load Balancer]
    ALB --> ASG[EC2 Auto Scaling group]
    ASG --> API[FastAPI]
    API --> RDS[(RDS PostgreSQL)]
    API --> Media[(S3 media)]
    API --> Docs[(S3 documents)]
    ASG --> CW[CloudWatch Logs]
    CW --> Alarms[Alarms and SNS]
```

---

## 2. VPC topology

Two AZs, three tiers, one NAT Gateway by default.

```mermaid
flowchart TB
    Internet((Internet)) --> IGW[Internet Gateway]
    IGW --> PublicA[Public subnet A]
    IGW --> PublicB[Public subnet B]
    PublicA --> ALB[ALB node]
    PublicB --> ALB
    PublicA --> NAT[NAT Gateway]
    NAT --> AppA[App subnet A]
    NAT --> AppB[App subnet B]
    AppA --> RDS[(RDS primary)]
    AppB --> RDS
    AppA --> Endpoint[S3 gateway endpoint]
    AppB --> Endpoint
    RDS --> DataA[Data subnet A]
    RDS --> DataB[Data subnet B]
```

---

## 3. Request path

A search request, from the SPA to the database.

```mermaid
sequenceDiagram
    autonumber
    participant B as Browser
    participant CF as CloudFront
    participant W as WAF
    participant A as ALB
    participant API as FastAPI
    participant DB as PostgreSQL

    B->>CF: GET app.example.com
    CF-->>B: index.html + hashed assets
    B->>W: GET api.example.com/api/v1/cars
    W->>A: allowed request
    A->>API: forward to healthy target
    API->>DB: SELECT cars without overlapping blocks
    DB-->>API: rows
    API-->>B: JSON + Cache-Control: no-store
```

---

## 4. Booking transaction

The constraint is the commit point.

```mermaid
sequenceDiagram
    autonumber
    participant B as Browser
    participant API as FastAPI
    participant DB as PostgreSQL

    B->>API: POST /bookings + Idempotency-Key
    API->>DB: BEGIN
    API->>DB: INSERT booking (pending)
    API->>DB: INSERT car_blocks [start, end)
    Note over DB: GiST exclusion constraint checks overlap
    alt no overlap
        DB-->>API: commit
        API->>DB: payment authorized + history
        API-->>B: 201 Created
    else overlap
        DB-->>API: SQLSTATE 23P01
        API->>DB: ROLLBACK
        API-->>B: 409 car_unavailable
    end
```

---

## 5. Data model

One availability table, one constraint, many consumers.

```mermaid
erDiagram
    users ||--o{ bookings : places
    locations ||--o{ cars : hosts
    locations ||--o{ bookings : pickup
    cars ||--o{ car_blocks : has
    cars ||--o{ car_images : shows
    bookings ||--|| car_blocks : owns
    bookings ||--o{ booking_history : records
    bookings ||--o{ booking_documents : requires
    bookings ||--|| payments : charges

    users {
        uuid id PK
        string email UK
        string password_hash
        string role
    }
    cars {
        uuid id PK
        uuid location_id FK
        string make
        string model
        int year
        string category
        int daily_rate_cents
        string status
    }
    bookings {
        uuid id PK
        string reference UK
        uuid customer_id FK
        uuid car_id FK
        date start_date
        date end_date
        string status
        int total_cents
        string idempotency_key
        timestamptz expires_at
    }
    car_blocks {
        uuid id PK
        uuid car_id FK
        daterange period
        string kind
        uuid booking_id FK
    }
    booking_documents {
        uuid id PK
        uuid booking_id FK
        string doc_type
        string s3_key UK
        string status
    }
    payments {
        uuid id PK
        uuid booking_id FK
        int amount_cents
        string status
    }
```

---

## 6. Booking state machine

Only staff can advance most transitions; cancellation has its own endpoint.

```mermaid
stateDiagram-v2
    [*] --> pending: create hold
    pending --> confirmed: confirm + capture
    pending --> expired: hold elapses
    pending --> cancelled: customer cancels
    confirmed --> active: staff starts trip
    confirmed --> completed: staff completes early
    confirmed --> cancelled: customer cancels
    active --> completed: staff returns car
    completed --> [*]
    cancelled --> [*]
    expired --> [*]
```

---

## 7. Deployment pipeline

No long-lived AWS keys, no SSH.

```mermaid
flowchart LR
    Dev[git push] --> CI[GitHub Actions CI]
    CI -->|tests pass| Artifacts[(API tarball)]
    CI -->|build| Web[(SPA build)]
    Artifacts --> ASG[ASG instance refresh]
    Web --> S3[(S3 web bucket)]
    S3 --> CF[CloudFront invalidation]
    ASG --> ALB[ALB]
    CF --> Users[Users]
    ALB --> Users
    GH[GitHub OIDC] -.->|short-lived role| CI
```

---

## 8. Presigned upload

The API authorizes; S3 receives the bytes.

```mermaid
sequenceDiagram
    autonumber
    participant B as Browser
    participant API as FastAPI
    participant S3 as S3 documents

    B->>API: POST /bookings/{id}/documents/presign
    API->>API: auth + ownership + type + size
    API-->>B: upload_url + fields + document_id
    B->>S3: multipart POST with signed fields
    S3-->>B: 204 No Content
    B->>API: POST /documents/{id}/confirm
    API->>S3: HEAD object
    S3-->>API: size + metadata
    API->>API: status=uploaded + history
    API-->>B: document metadata
```

---

## 9. Observability

Logs answer why; metrics answer whether; alarms answer now.

```mermaid
flowchart LR
    API[FastAPI JSON logs] --> Agent[CloudWatch agent]
    Agent --> Logs[CloudWatch Logs]
    ALB[ALB metrics] --> CW[CloudWatch metrics]
    EC2[EC2 metrics] --> CW
    RDS[RDS metrics] --> CW
    WAF[WAF metrics] --> CW
    Logs --> Insights[Logs Insights]
    CW --> Alarms[7 alarms]
    Alarms --> SNS[SNS topic]
    SNS --> Email[Email subscriber]
    CW --> Dashboard[CloudWatch dashboard]
    Budget[AWS Budget] --> Email
```

---

## 10. Failure domains

What survives an AZ failure, an instance loss, and a database failover.

```mermaid
flowchart TB
    subgraph AZA[Availability Zone A]
        ALBA[ALB node]
        AppA[API instance]
        DataA[(RDS primary)]
    end
    subgraph AZB[Availability Zone B]
        ALBB[ALB node]
        AppB[API instance]
        DataB[(RDS standby)]
    end
    ALBA --- ALBB
    AppA --> DataA
    AppB --> DataA
    DataA -. synchronous replication .-> DataB
    AppA -. replaced by ASG .-> AppB
```
