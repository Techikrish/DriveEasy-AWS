# Diagrams

Ten Mermaid sources used by the documentation and the article. Each file renders on GitHub and in the MkDocs site.

| File | Shows |
|---|---|
| `01-system-context.mmd` | The whole system: browser, CloudFront, API, data stores |
| `02-vpc-topology.mmd` | VPC, subnets, NAT, ALB, RDS, S3 endpoint |
| `03-request-path.mmd` | A search request from browser to database |
| `04-booking-transaction.mmd` | The booking transaction and the exclusion constraint |
| `05-data-model.mmd` | Tables and relationships |
| `06-booking-state-machine.mmd` | Booking lifecycle |
| `07-deployment-pipeline.mmd` | CI, OIDC, release upload, instance refresh |
| `08-upload-flow.mmd` | Presigned document upload |
| `09-observability.mmd` | Logs, metrics, alarms, dashboard, budget |
| `10-failure-domains.mmd` | AZ failure, instance loss, database failover |

The rendered versions live in the [documentation](../docs/diagrams.md).
