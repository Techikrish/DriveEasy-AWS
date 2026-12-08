# 05 · Networking

!!! abstract "Chapter goals"
    Design a two-AZ VPC, explain every route, and prove that the database is unreachable from the internet.

---

## The address plan

The VPC is `10.20.0.0/16`. It is split into `/20` subnets: four bits of subnetting gives sixteen subnets, enough for three tiers across two AZs plus room to grow.

| Tier | AZ A | AZ B | Route |
|---|---|---|---|
| Public | `10.20.0.0/20` | `10.20.16.0/20` | `0.0.0.0/0` → Internet Gateway |
| Application | `10.20.32.0/20` | `10.20.48.0/20` | `0.0.0.0/0` → NAT Gateway |
| Data | `10.20.64.0/20` | `10.20.80.0/20` | `0.0.0.0/0` → NAT Gateway |

A `/20` has 4,091 usable IPs. That is far more than this demo needs, but it leaves space for a second environment or a larger fleet without re-addressing. AWS reserves five addresses per subnet.

```mermaid
flowchart TB
    IGW[Internet Gateway] --> PublicA[Public 10.20.0.0/20]
    IGW --> PublicB[Public 10.20.16.0/20]
    PublicA --> NAT[NAT Gateway + EIP]
    PublicA --> ALB[ALB nodes]
    PublicB --> ALB
    NAT --> AppA[App 10.20.32.0/20]
    NAT --> AppB[App 10.20.48.0/20]
    AppA --> RDS[(RDS primary)]
    AppB --> RDS
    AppA --> Endpoint[S3 Gateway Endpoint]
    AppB --> Endpoint
    RDS --> DataA[Data 10.20.64.0/20]
    RDS --> DataB[10.20.80.0/20]
```

The ALB spans both public subnets. The Auto Scaling group spans both app subnets. The RDS subnet group spans both data subnets. That is what makes an AZ failure survivable: each tier has a presence in both zones.

---

## Why three tiers?

A common shortcut is two subnets: public and private, with the database in the private subnet. That works, but it conflates two different security boundaries:

- The app tier needs outbound internet access (S3, Secrets Manager, package installs at boot).
- The data tier should have **no** outbound internet path and no reason to initiate connections.

Separate data subnets let you give RDS a route table with no default route at all. The database can still be reached from the app subnets over the local VPC route, but it cannot call out. That is a useful property for a database and a good habit to build.

In this stack, the data subnets share the private route tables with the app subnets, so they do have a NAT route. A stricter production layout would give the data tier its own route table with only the local route. The security group still prevents the database from accepting anything except 5432 from the app group.

!!! note "The trade-off is visible"
    If you want the stricter version, add a `data` route table with no `0.0.0.0/0` route and associate the data subnets with it. The app tier keeps its NAT route. This is a good first Terraform exercise.

---

## The NAT Gateway decision

A NAT Gateway costs roughly **$0.045 per hour** plus data processing. One gateway is about **$33/month**; two are about **$66/month**. For a demo, Terraform defaults to one:

```hcl
single_nat_gateway = true
```

The trade-off: if the AZ containing the NAT Gateway fails, the app subnets in the other AZ lose outbound internet. They can still serve requests that only need the database and S3 (the S3 gateway endpoint is regional), but package installs, Secrets Manager calls, and CloudWatch log shipping may fail until the AZ recovers.

For production, set:

```hcl
single_nat_gateway = false
```

Terraform then creates one NAT Gateway per AZ and a route table per AZ pointing at the local one. That is the correct availability posture. It is also the single biggest line item in the demo bill, which is why the default is cheap.

---

## The S3 gateway endpoint

S3 traffic from the private subnets goes through a **gateway VPC endpoint**, not the NAT Gateway. The endpoint is attached to the private route tables and adds a route for the S3 prefix list. Benefits:

- No NAT data-processing charges for uploads, downloads, or release tarballs.
- Traffic stays on the AWS network.
- The bucket policy can restrict access to the VPC endpoint if you want.

The endpoint is regional. It does not need an ENI or a security group. It is one of the few AWS cost wins that is also a security win.

Secrets Manager, CloudWatch, and SSM do **not** have a gateway endpoint in this stack; they go through NAT. Interface endpoints would remove that dependency but add per-AZ ENIs and hourly cost. For a demo, NAT is the simpler trade.

---

## Security groups

Security groups are stateful firewalls attached to ENIs. The stack uses three, with rules that reference other groups rather than CIDR blocks wherever possible.

| Group | Inbound | Outbound |
|---|---|---|
| `alb` | 80, 443 from `0.0.0.0/0` | 8000 to `app` group |
| `app` | 8000 from `alb` group | 5432 to `db`; 443 to internet; DNS to resolver; NTP to time sync |
| `db` | 5432 from `app` group | none |

```mermaid
flowchart LR
    Internet((Internet)) -->|80/443| ALB[alb SG]
    ALB -->|8000| APP[app SG]
    APP -->|5432| DB[db SG]
    APP -->|443 via NAT| AWS[AWS APIs]
```

A group reference means "any ENI with this group," not an IP range. When the Auto Scaling group adds an instance, it automatically gets the app group and can talk to the database. When an instance is replaced, the old ENI disappears and the rule follows the group, not the IP.

The database group has **no outbound rules**. That is intentional: RDS does not initiate connections. If you add a rule, ask what it is for.

---

## Route tables

| Route table | Associated subnets | Routes |
|---|---|---|
| Public | Public A/B | Local + `0.0.0.0/0` → IGW |
| Private A | App A, Data A | Local + `0.0.0.0/0` → NAT + S3 prefix → endpoint |
| Private B | App B, Data B | Local + `0.0.0.0/0` → NAT + S3 prefix → endpoint |

The local route (`10.20.0.0/16`) is implicit. The app subnets can reach the data subnets because they are in the same VPC; the security group decides whether the traffic is allowed.

A subnet is public if its route table has a route to an Internet Gateway **and** the resource has a public IP. The public subnets set `map_public_ip_on_launch = true`, which is appropriate for the ALB and NAT Gateway. The app subnets do not.

---

## Flow logs (optional exercise)

VPC flow logs record connection metadata: source, destination, port, and whether the security group allowed the traffic. They are useful for:

- Proving that the database receives no traffic from the internet.
- Debugging a security group change.
- Seeing which NAT Gateway handled a connection.

They are **not included** in the main configuration, because they add a CloudWatch log group, an IAM role, and ingestion cost. Adding them is a good exercise once you are comfortable with the core stack:

1. Create a log group and an IAM role that `vpc-flow-logs.amazonaws.com` can assume.
2. Add an `aws_flow_log` resource for the VPC.
3. Set a short retention period, capture a few queries, then remove it.

If you add flow logs, read them in CloudWatch Logs Insights. The `action` field tells you whether the security group accepted or rejected the traffic.

---

## Lab: prove the database is private

You need a deployed stack and the instance ID from the Auto Scaling group.

1. Find an instance:

```bash
aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names "$(terraform output -raw autoscaling_group_name)" \
  --query 'AutoScalingGroups[0].Instances[0].InstanceId' --output text
```

2. Start a Session Manager shell (no SSH key, no bastion):

```bash
aws ssm start-session --target <instance-id>
```

3. From the instance, resolve the database endpoint and try to connect:

```bash
getent hosts <database-endpoint>
timeout 5 bash -c '</dev/tcp/<database-endpoint>/5432' && echo open || echo closed
```

The app instance should succeed because it is in the app security group.

4. From your laptop, try the same host and port. It should time out. The RDS endpoint is a private DNS name; even if it resolves, the security group has no rule for your IP.

5. In the RDS console, confirm **Publicly accessible = No**.

Expected conclusion: the only path to 5432 is from an ENI in the app security group.

---

## Common mistakes

| Mistake | Symptom | Fix |
|---|---|---|
| App subnets have `map_public_ip_on_launch = true` | Instances get public IPs | Set it to false for app subnets |
| Database SG allows `0.0.0.0/0` on 5432 | RDS is reachable from anywhere with credentials | Reference the app SG |
| One NAT Gateway in a multi-AZ production stack | AZ failure removes egress | `single_nat_gateway = false` |
| Public route table associated with app subnets | App tier becomes public | Associate private route tables |
| No S3 endpoint | NAT data charges grow with uploads | Add the gateway endpoint |
| ALB in only one subnet | ALB creation fails or AZ redundancy is lost | Use at least two public subnets |

---

## Check yourself

??? question "Why does the ALB need two public subnets but the NAT Gateway only one?"
    An ALB requires at least two AZs. A single NAT Gateway is a cost choice, not an availability requirement; it lives in one public subnet and serves both private route tables. For production, use one NAT per AZ.

??? question "What makes a subnet public?"
    A route to an Internet Gateway, plus a resource with a public IP (or an ELB that is internet-facing). The route alone is not enough; the address is what makes it reachable.

??? question "Why reference a security group instead of a CIDR in the app ingress rule?"
    Group references follow instances as they scale and are replaced. A CIDR would need to be updated whenever the subnet or instance addressing changed, and it would allow any host in that range.

??? question "What traffic still goes through NAT after adding the S3 gateway endpoint?"
    Secrets Manager, CloudWatch Logs, SSM, package repositories, and any other AWS or internet API that does not have a gateway endpoint. Interface endpoints could remove some of those, at a cost.

---

Next: [06 · Compute and the ALB](06-compute.md)
