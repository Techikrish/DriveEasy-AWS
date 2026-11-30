# 09 · Security and edge

!!! abstract "Chapter goals"
    Name every trust boundary, explain what each IAM policy allows, and understand where WAF, TLS, and application authorization overlap.

---

## The threat model in one page

The demo defends against:

| Threat | Control |
|---|---|
| Someone reads another customer's booking or document | JWT auth, ownership checks, `404` for non-owners |
| Someone uploads a huge or wrong-type file | Presign conditions, content-type allowlist, `HEAD` size check |
| Someone reaches the database directly | Private subnets, database SG, no public access |
| Someone calls the API with stolen long-lived keys | No long-lived AWS keys; instance role and OIDC only |
| Someone scrapes or floods the API | WAF rate limit and managed rules |
| Someone reads the SPA bucket directly | Public access block; CloudFront OAC only |
| Someone reads data at rest | S3 SSE, RDS encryption, encrypted EBS |
| Someone reads data in transit | TLS at the edge; `sslmode=require` to RDS |
| A secret lands in the repo | Secrets Manager, `.env` ignored, no secrets in user data |
| A deploy role is over-scoped | Deploy policy limited to the buckets, distribution, ASG, SSM |

It does **not** defend against a determined insider, a compromised AWS account, a supply-chain attack on a Python or npm package, or a real payment fraudster. Those need organisational controls, dependency pinning, and a payment provider.

---

## Trust boundaries

```mermaid
flowchart LR
    Internet((Internet)) -->|443| Edge[CloudFront / WAF]
    Edge -->|OAC| S3W[(S3 web)]
    Edge -->|ALB SG| ALB[ALB]
    ALB -->|app SG :8000| EC2[EC2]
    EC2 -->|db SG :5432| RDS[(RDS)]
    EC2 -->|instance role| AWS[AWS APIs]
    Browser[Browser] -->|presigned POST/GET| S3D[(S3 docs)]
```

Five boundaries matter:

1. **Internet to edge.** WAF sees the request before the ALB. The ALB security group accepts 80/443 from anywhere, because it must. The WAF web ACL is associated with the ALB, so a request that bypasses WAF would have to bypass the ALB too.
2. **Edge to app.** The app security group accepts 8000 only from the ALB security group. There is no CIDR rule and no public IP on the instances.
3. **App to data.** The database security group accepts 5432 only from the app security group. RDS is not publicly accessible.
4. **App to AWS.** The instance profile grants narrow S3, Secrets Manager, CloudWatch, and SSM permissions. There are no access keys on disk.
5. **Browser to S3.** Presigned URLs are scoped to one key, one method, and fifteen minutes. The bucket blocks public access.

Each boundary has a control that fails closed. If the security group reference is wrong, the connection is refused. If the presign is wrong, S3 returns `403`. If the token is wrong, the API returns `401`.

---

## Authentication and authorization

Authentication is a JWT signed with HS256. The token contains `sub` (user ID), `role`, `iss`, `iat`, and `exp`. It expires after 60 minutes. The API validates the signature, issuer, and expiry, then loads the user and checks `is_active`.

Authorization has three layers:

| Layer | Example | Failure |
|---|---|---|
| Role dependency | `StaffUser`, `AdminUser` | `403` |
| Ownership check | `get_booking(db, user, booking_id)` | `404` |
| State check | Cannot cancel a completed booking | `409` |

The role check is coarse: staff and admin can see all bookings. The ownership check is fine-grained: a customer can only see their own. Both are enforced in the service layer, not just the route, so a new route cannot forget them by accident.

The `404` choice is deliberate. If customer A requests customer B's booking and gets `403`, A learns the booking exists. If A gets `404`, the response is indistinguishable from a random UUID. The same applies to documents and car images.

!!! warning "JWT in localStorage"
    The SPA stores the token in `localStorage` for simplicity. That makes it readable by any script on the origin, so an XSS bug becomes token theft. A production app would use an HttpOnly, Secure, SameSite cookie with a short-lived access token and a refresh token, plus a strict Content Security Policy. The demo's choice is a teaching trade-off, not a recommendation.

Passwords are hashed with Argon2id via `argon2-cffi`. The seed passwords are intentionally simple and only exist locally. Registration enforces a minimum length and a valid email. Login returns the same error for an unknown email and a wrong password, so it does not enumerate accounts.

---

## The instance role

The EC2 role has four kinds of permission:

```json
{
  "ReadReleaseArtifacts": "s3:GetObject on artifacts/*",
  "ReadWriteCarImages": "s3:GetObject,PutObject,DeleteObject on media/*",
  "ReadWriteBookingDocuments": "s3:GetObject,PutObject,DeleteObject on documents/*",
  "ReadApplicationSecrets": "secretsmanager:GetSecretValue on two secret ARNs",
  "WriteApplicationLogs": "logs:CreateLogStream,PutLogEvents on one log group"
}
```

Plus two AWS-managed policies: `AmazonSSMManagedInstanceCore` for Session Manager and `CloudWatchAgentServerPolicy` for the agent.

Notice what is **not** there:

- No `s3:*` on `*`.
- No access to the web bucket. The API never writes the SPA.
- No `secretsmanager:ListSecrets`. It knows the two ARNs from user data.
- No `iam:*`, no `ec2:*`, no `rds:*`.
- No `s3:ListAllMyBuckets`.

The instance can read its release, read and write the two data buckets, read its two secrets, and write one log group. That is the whole runtime identity.

The `ListBuckets` statement in the policy is actually `s3:ListBucket` on the three specific buckets, which is what `/ready` needs to call `head_bucket`. The name is slightly misleading; the resource list is narrow.

---

## Secrets Manager

Two secrets:

| Secret | Contents | Consumer |
|---|---|---|
| Database | JSON with `username`, `password`, `host`, `port`, `dbname`, `url` | User data at boot |
| App | JSON with `jwt_secret` | User data at boot |

The database password is generated by Terraform with `random_password` (32 characters, no special characters to avoid URL-escaping bugs). The JWT secret is generated the same way. Both are marked sensitive in Terraform and never printed in outputs.

The instance fetches them with the instance role:

```bash
DB_SECRET=$(aws secretsmanager get-secret-value \
  --secret-id "$DB_SECRET_ARN" --query SecretString --output text)
DB_URL=$(printf '%s' "$DB_SECRET" | jq -r .url)
```

It writes `/etc/driveeasy/api.env` with mode `0640`, owned by `root:driveeasy`. The systemd unit reads it as `EnvironmentFile`. The `driveeasy` user can read the file; other users cannot.

!!! warning "Terraform state contains the password"
    `random_password` is stored in the state file, and so is the secret version. The state bucket must be encrypted, versioned, and access-controlled. The bootstrap module does that. If you use a shared state bucket, treat it as a production secret store.

Rotation is a manual exercise in the demo: update the secret, restart the service, and verify. In production you would use Secrets Manager rotation with a Lambda, or RDS-managed rotation, and make the app tolerate a brief credential change.

---

## WAF

The web ACL has four rules, evaluated in order:

| Priority | Rule | Action |
|---|---|---|
| 0 | Per-IP rate limit, 2,000 requests per 5 minutes | Block |
| 1 | AWSManagedRulesCommonRuleSet | Block on match |
| 2 | AWSManagedRulesKnownBadInputsRuleSet | Block on match |
| 3 | AWSManagedRulesAmazonIpReputationList | Block on match |

The rate limit is deliberately low enough to trigger in a lab and high enough not to bother a human. A real API would tune it per route and per authenticated user, not just per IP. NAT and corporate proxies can put many users behind one IP, so a naive per-IP limit can block legitimate traffic.

WAF logs are not enabled by default in this stack. To debug a block, enable logging to a CloudWatch log group or an S3 bucket, then inspect `action`, `terminatingRuleId`, and the request headers. Without logs, a `403` from WAF looks like a `403` from the app.

!!! note "WAF is not a substitute for application authorization"
    WAF blocks patterns and volume. It cannot know that booking `abc` belongs to customer `xyz`. The API still checks ownership on every request.

The managed rule groups are a baseline, not a tuned ruleset. In a real rollout, start the common rule set in count mode, watch the sampled requests for a week, then switch to block. The Terraform comments say this; the demo ships block mode so the lab is visible.

---

## TLS and DNS

When `domain_name` is set, Terraform creates two ACM certificates:

- **App certificate** in `us-east-1`, required by CloudFront.
- **API certificate** in the workload region, attached to the ALB.

Both use DNS validation. Terraform creates the validation records in the Route 53 zone, waits for `aws_acm_certificate_validation`, then creates the alias records:

- `app.example.com` → CloudFront distribution.
- `api.example.com` → ALB.

The ALB listener on port 80 redirects to 443 when a certificate exists. The HTTPS listener uses `ELBSecurityPolicy-TLS13-1-2-2021-06`, which allows TLS 1.2 and 1.3 and disables older ciphers.

Without a domain, the stack still works:

- The SPA is served from the CloudFront distribution hostname over HTTPS.
- The API is served from the ALB DNS name over HTTP.

That is fine for a lab and unacceptable for production. The API carries JWTs and personal data; HTTP would expose both. The deployment-day guide in the article makes the domain a required step for anything beyond a test.

---

## GitHub OIDC

The CI module creates:

- An OIDC provider for `token.actions.githubusercontent.com` (or reuses one).
- A role `driveeasy-github-deploy` that trusts a token only when:
  - `aud` is `sts.amazonaws.com`
  - `sub` is `repo:<owner>/<repo>:ref:refs/heads/main`

The role policy allows:

- `s3:PutObject`, `s3:DeleteObject` on the web bucket.
- `s3:PutObject` on `artifacts/releases/*`.
- `cloudfront:CreateInvalidation` on one distribution.
- `autoscaling:StartInstanceRefresh`, `DescribeInstanceRefreshes`.
- `ssm:SendCommand`, `GetCommandInvocation` on instances.
- `ec2:DescribeInstances`, `autoscaling:DescribeAutoScalingGroups`.
- Terraform state access if the state bucket and lock table names are provided.

There are no long-lived AWS keys in GitHub. The workflow requests a short-lived token, assumes the role, and the credentials expire. If the repository is renamed or the branch changes, the trust policy must be updated; that is a feature, not a bug.

!!! warning "The subject condition is the security boundary"
    A trust policy that allows `repo:owner/*` or any branch is much weaker. Keep the subject pinned to the exact repository and branch, and use GitHub Environments with required reviewers for production applies.

---

## Application hardening already in the code

- Pydantic validates every request body and query parameter.
- SQLAlchemy uses bound parameters; there is no string-built SQL.
- Errors share one shape and include a request ID, not a stack trace.
- `X-Request-ID` is propagated from the ALB or generated per request.
- The API sets `Cache-Control: no-store` on dynamic responses.
- Uploads are type- and size-checked twice (presign and confirm).
- Filenames are sanitised before they become keys.
- The database constraint is the final authority on availability, not the UI.
- The admin routes require `admin`; staff routes require `staff` or `admin`.
- Health and readiness are separate; readiness checks dependencies.

---

## Lab: trigger the WAF rate limit

You need a deployed stack with a domain or the ALB DNS name.

```bash
for i in $(seq 1 2500); do
  curl -s -o /dev/null -w "%{http_code}\n" "http://<alb-dns>/health" &
  if (( i % 50 == 0 )); then wait; fi
done | sort | uniq -c
```

Expected: most requests return `200`, then a growing share return `403` once the five-minute window fills. The ALB itself stays healthy; the block happens at WAF.

To confirm the source:

1. Open the WAF console → Web ACLs → the DriveEasy ACL → Sampled requests.
2. Look for `RateLimitPerIp` as the terminating rule.
3. Wait five minutes and retry; the block clears.

!!! warning "Do not run this against a shared or production ALB"
    A rate-limit test is indistinguishable from an attack. Use your own demo stack, and keep the burst short.

---

## Common mistakes

| Mistake | Consequence | Fix |
|---|---|---|
| `"Action": "s3:*"` on `"Resource": "*"` | One bug can read every bucket | Scope to the three buckets and needed actions |
| Trust policy allows any branch | A pull request can assume the deploy role | Pin `sub` to `refs/heads/main` |
| JWT secret in the repo | Anyone can mint tokens | Secrets Manager + rotation |
| `publicly_accessible = true` on RDS | Database on the internet | Private subnets + SG reference |
| WAF only on CloudFront | API origin unprotected if reached directly | Associate WAF with the ALB |
| `Access-Control-Allow-Origin: *` on the API | Any site can call it with a stolen token | Explicit origin list |
| Logging full request bodies | Passwords and documents in logs | Log metadata only; redact |
| No rate limit on login | Credential stuffing | WAF rule + app-level lockout |

---

## Check yourself

??? question "Why does the API return `404` for another customer's booking instead of `403`?"
    `403` confirms the resource exists. `404` makes "not yours" indistinguishable from "not found", which avoids leaking identifiers.

??? question "What can the EC2 instance role do, and what can it not do?"
    It can read releases, read/write media and documents, read two secrets, write one log group, and use SSM. It cannot touch the web bucket, list all secrets, manage IAM, or change the network.

??? question "Why are there two ACM certificates?"
    CloudFront requires its certificate in `us-east-1` regardless of where the rest of the stack runs. The ALB uses a certificate in its own region. Both are DNS-validated in the same Route 53 zone.

??? question "What is the difference between WAF and the API's authorization checks?"
    WAF filters traffic by pattern and rate before it reaches the app. The API checks identity, role, ownership, and state for every request. WAF cannot replace the latter.

??? question "Why is an OIDC subject condition better than storing an access key in GitHub?"
    The key is long-lived and works from anywhere. An OIDC token is short-lived and only trusted for a specific repository, branch, and audience. There is nothing to leak from the repository.

---

Next: [10 · Observability and cost](10-observability.md)
