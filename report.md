# COMP5349 Cloud Computing — Assignment 2: AWS Project
## Deployment Report

**Student:** Muhammad Naufal Azwar  
**SID:** [Your SID]  
**Date:** 18 May 2026  

---

## 1. Introduction

This report describes the deployment of an event-driven PDF retrieval-augmented generation (RAG) comparison application on Amazon Web Services. The application lets users upload PDF documents through a web interface and compare two text chunking strategies—fixed-size and paragraph-aware—by issuing retrieval queries against the generated chunks. Retrieval is performed locally using TF-IDF cosine similarity, avoiding any dependency on external LLM APIs.

The central architectural challenge is decoupling the HTTP upload request from the computationally expensive chunking work. This is addressed through an event-driven pipeline: the web tier writes PDFs to Amazon S3, an S3 event notification fans out through Amazon SNS to two Amazon SQS queues, and two dedicated EC2 worker instances each consume one queue. Application state, processing results, and chunks are persisted in Amazon RDS PostgreSQL. The entire infrastructure is managed as code using Terraform and runs inside a custom VPC across two availability zones in `us-east-1`.

---

## 2. Architecture Diagram

```
┌──────────────────────────────────────────────────────────────────────────────────────────────────┐
│                                        AWS Cloud  (us-east-1)                                    │
│                                                                                                  │
│  ┌─────────────────────────────────────────────────────────────────────────────────────────────┐ │
│  │                                   VPC  10.0.0.0/16                                         │ │
│  │                                                                                             │ │
│  │        ① User HTTP :80                                                                      │ │
│  │         │                                                                                   │ │
│  │         ▼  [Internet Gateway]                                                               │ │
│  │  ┌──────────────────────────────────────────────────────────────────────────┐               │ │
│  │  │                  Public Subnets                                          │               │ │
│  │  │  ┌─────────────────────────┐      ┌─────────────────────────┐           │               │ │
│  │  │  │  AZ-1  10.0.1.0/24     │      │  AZ-2  10.0.2.0/24     │           │               │ │
│  │  │  │  ┌───────────────────┐  │      │                         │           │               │ │
│  │  │  │  │   NAT Gateway     │  │      │                         │           │               │ │
│  │  │  │  └─────────┬─────────┘  │      │                         │           │               │ │
│  │  │  └────────────┼────────────┘      └─────────────────────────┘           │               │ │
│  │  │               │ (outbound for private instances)                         │               │ │
│  │  │  ┌────────────────────────────────────────────────────────┐             │               │ │
│  │  │  │         Application Load Balancer  (pdf-rag-alb)       │             │               │ │
│  │  │  │              HTTP Listener :80  →  Target Group :5000  │             │               │ │
│  │  │  └────────────────────────────┬───────────────────────────┘             │               │ │
│  │  └───────────────────────────────┼─────────────────────────────────────────┘               │ │
│  │                                  │ ②                                                        │ │
│  │  ┌───────────────────────────────┼─────────────────────────────────────────────────────┐   │ │
│  │  │                  Private Subnets                                                     │   │ │
│  │  │  ┌────────────────────────────┴────────────┐  ┌──────────────────────────────────┐  │   │ │
│  │  │  │  AZ-1  10.0.11.0/24                     │  │  AZ-2  10.0.12.0/24             │  │   │ │
│  │  │  │                                          │  │                                  │  │   │ │
│  │  │  │  ┌──────────────────────────────────┐   │  │                                  │  │   │ │
│  │  │  │  │  Web ASG  (pdf-rag-asg-web)      │   │  │                                  │  │   │ │
│  │  │  │  │  ┌────────────────────────────┐  │   │  │                                  │  │   │ │
│  │  │  │  │  │  EC2 t3.small              │  │   │  │                                  │  │   │ │
│  │  │  │  │  │  Flask app.py  :5000       │  │──③──▶  S3  pdf-rag-uploads-14fab43a    │  │   │ │
│  │  │  │  │  │  (desired=1, max=2)        │  │   │  │   uploads/   (PDFs)              │  │   │ │
│  │  │  │  │  └────────────────────────────┘  │   │  │   bootstrap/ (app code)          │  │   │ │
│  │  │  │  └──────────────────────────────────┘   │  │         │ ④                      │  │   │ │
│  │  │  │                    ⑨ (SELECT)            │  │         ▼                        │  │   │ │
│  │  │  │  ┌──────────────────────────────────┐   │  │  SNS  pdf-rag-s3-upload-events   │  │   │ │
│  │  │  │  │  Worker ASG  (pdf-rag-worker-    │   │  │         │ ⑤ fan-out              │  │   │ │
│  │  │  │  │    fixed)  desired=1             │   │  │    ┌────┴──────────────────┐     │  │   │ │
│  │  │  │  │  ┌────────────────────────────┐  │   │  │    ▼                       ▼     │  │   │ │
│  │  │  │  │  │  EC2 t3.small              │──⑥──▶  │  SQS               SQS          │  │   │ │
│  │  │  │  │  │  worker_fixed_size.py      │  │   │  │  pdf-rag-          pdf-rag-     │  │   │ │
│  │  │  │  │  └────────────────────────────┘  │   │  │  fixed-size        paragraph-   │  │   │ │
│  │  │  │  └──────────────────────────────────┘   │  │       │            aware  │      │  │   │ │
│  │  │  │           ⑧ (INSERT chunks)             │  │       │ ⑥             ⑥ │      │  │   │ │
│  │  │  │  ┌──────────────────────────────────┐   │  │       ▼               ▼  │      │  │   │ │
│  │  │  │  │  Worker ASG  (pdf-rag-worker-    │   │  └───────────────────────────┘      │  │   │ │
│  │  │  │  │    paragraph)  desired=1         │   │                                     │  │   │ │
│  │  │  │  │  ┌────────────────────────────┐  │   │                                     │  │   │ │
│  │  │  │  │  │  EC2 t3.small              │──⑥──▶                                     │  │   │ │
│  │  │  │  │  │  worker_paragraph_aware.py │  │   │                                     │  │   │ │
│  │  │  │  │  └────────────────────────────┘  │   │                                     │  │   │ │
│  │  │  │  └──────────────────────────────────┘   │                                     │  │   │ │
│  │  │  │           ⑧ (INSERT chunks)             │                                     │  │   │ │
│  │  │  │  ┌─────────────────────────────────────────────────────────────────────────┐  │   │ │
│  │  │  │  │  RDS PostgreSQL 15  (pdf-rag-postgres)  db.t3.micro                     │  │   │ │
│  │  │  │  │  DB Subnet Group across AZ-1 and AZ-2  —  not publicly accessible       │  │   │ │
│  │  │  │  └─────────────────────────────────────────────────────────────────────────┘  │   │ │
│  │  │  └──────────────────────────────────────────┘  └──────────────────────────────────┘  │   │ │
│  │  └─────────────────────────────────────────────────────────────────────────────────────┘   │ │
│  └─────────────────────────────────────────────────────────────────────────────────────────────┘ │
└──────────────────────────────────────────────────────────────────────────────────────────────────┘

Data Flow:
  ① User  ──HTTP :80──▶  Internet Gateway  ──▶  ALB
  ② ALB  ──HTTP :5000──▶  Web EC2 (Flask)
  ③ Web EC2  ──PutObject──▶  S3  uploads/<key>.pdf
  ④ S3  ──ObjectCreated event──▶  SNS
  ⑤ SNS  ──fan-out (raw delivery)──▶  SQS fixed-size  +  SQS paragraph-aware
  ⑥ Worker EC2  ──ReceiveMessage (long-poll)──▶  SQS  (each worker its own queue)
  ⑦ Worker EC2  ──GetObject──▶  S3  (download PDF for processing)
  ⑧ Worker EC2  ──INSERT chunks, UPDATE status──▶  RDS
  ⑨ Web EC2  ──SELECT documents / chunks / results──▶  RDS
  ⑩ Web & Worker EC2  ──outbound via NAT Gateway──▶  S3, SQS, SSM endpoints
```

**Figure 1.** Architecture of the deployed PDF RAG comparison application.

> **Note:** Recreate this diagram in draw.io using AWS architectural icons before submission. Hand-drawn or ASCII diagrams are not accepted for marking.

---

## 3. Web Application Deployment Description

### 3.1 Web Tier and Load Balancer

The web application (`app.py`) is a Flask application listening on port 5000. It is deployed on `t3.small` Amazon Linux 2023 EC2 instances managed by an Auto Scaling Group named `pdf-rag-asg-web`. The ASG is configured with a desired capacity of 1, minimum of 1, and maximum of 2 instances. Instances are launched into the **private subnets** (`10.0.11.0/24` and `10.0.12.0/24`) and have no public IP addresses, so they cannot be reached directly from the internet.

The **Application Load Balancer** (`pdf-rag-alb`) is placed in the two **public subnets** (`10.0.1.0/24`, `10.0.2.0/24`) and serves as the sole public entry point. An HTTP listener on port 80 forwards all requests to the target group `pdf-rag-tg-web`, which routes traffic to the web instances on port 5000. The target group performs ELB health checks against `GET /` expecting HTTP 200, with a 600-second grace period to accommodate dependency installation on new instances.

**Table 1.** Web tier and ALB security group rules.

| Security Group | Direction | Port | Source / Destination | Justification |
|---|---|---|---|---|
| `pdf-rag-alb-sg` | Inbound | 80 | `0.0.0.0/0` | Allow HTTP from all clients |
| `pdf-rag-alb-sg` | Outbound | All | `0.0.0.0/0` | Allow ALB to reach web instances |
| `pdf-rag-web-sg` | Inbound | 5000 | `pdf-rag-alb-sg` | Flask reachable from ALB only |
| `pdf-rag-web-sg` | Outbound | All | `0.0.0.0/0` | Allow web instances to reach S3, RDS, SSM |

The ALB ingress is open to `0.0.0.0/0`. This is broader than strictly required; in a production environment it would be restricted to a known IP range. For this demonstration deployment the client IP is not fixed, so unrestricted inbound HTTP is acceptable.

The web instance is deployed into the private subnet. The only way to reach Flask on port 5000 is through the ALB, enforced by the web security group which accepts traffic on port 5000 exclusively from the ALB security group.

The launch template references the `LabInstanceProfile` instance profile (AWS Academy constraint — custom IAM roles cannot be created in Learner Lab). Application code, environment variables, and the systemd service are configured at launch via a user data script (`web_user_data.sh`), which downloads the application bundle from S3, installs Python dependencies with `python3 -m pip install`, writes environment variables to `/etc/sysconfig/pdf-rag`, and starts the `pdf-rag-web` systemd service.

### 3.2 Worker Tier

Two separate ASGs run one worker instance each, one per chunking strategy:

**Table 2.** Worker ASG configuration.

| ASG Name | Worker Script | SQS Queue |
|---|---|---|
| `pdf-rag-worker-fixed` | `worker_fixed_size.py` | `pdf-rag-fixed-size` |
| `pdf-rag-worker-paragraph` | `worker_paragraph_aware.py` | `pdf-rag-paragraph-aware` |

Each ASG runs exactly one `t3.small` Amazon Linux 2023 instance (desired=1, min=1, max=1) in the **private subnets**. Workers use an EC2 health check (not ELB), so they are never registered with the ALB and receive no inbound web traffic. They are fully separated from the web request path.

The worker instances reach AWS service endpoints (S3, SQS) and RDS through the **NAT Gateway** in the public subnet, which provides outbound internet access from the private subnets without exposing the instances to inbound traffic.

Each worker runs as a `systemd` service (`pdf-rag-worker.service`), executing a continuous loop that long-polls its assigned SQS queue (`WaitTimeSeconds=20`). On receiving a message, the worker: (1) downloads the PDF from S3; (2) extracts text using `pypdf`; (3) applies the chunking strategy; (4) writes chunks and statistics to RDS; (5) deletes the SQS message. Failed messages are left on the queue and reappear after the visibility timeout for reprocessing.

**Table 3.** Worker security group rules.

| Security Group | Direction | Port | Source / Destination | Justification |
|---|---|---|---|---|
| `pdf-rag-worker-sg` | Inbound | — | — | No inbound rules (no public traffic) |
| `pdf-rag-worker-sg` | Outbound | All | `0.0.0.0/0` | Reach S3, SQS, RDS, SSM via NAT |

The same `LabInstanceProfile` is used for workers. In a production deployment, a separate least-privilege role would be created with only the permissions listed in Table 4. The Academy environment does not permit custom role creation, so the shared profile is an accepted constraint.

**Table 4.** Required worker IAM permissions (least-privilege reference).

| Service | Actions | Scope |
|---|---|---|
| S3 | `s3:GetObject`, `s3:ListBucket` | Uploads bucket |
| SQS | `sqs:ReceiveMessage`, `sqs:DeleteMessage`, `sqs:GetQueueAttributes`, `sqs:ChangeMessageVisibility` | Both queues |
| SSM | Session Manager actions | `*` |

### 3.3 Database and Storage

**Amazon RDS PostgreSQL**

The database is an RDS PostgreSQL 15 instance (`db.t3.micro`, 20 GB gp3 storage) named `pdf-rag-postgres`, deployed in a DB subnet group spanning both private subnets. `publicly_accessible = false` ensures no public endpoint is assigned. The connection string is injected into EC2 instances as the `DATABASE_URL` environment variable at launch via the user data template.

The schema contains five tables: `documents`, `processing_runs`, `chunks`, `retrieval_queries`, and `retrieval_results`. The web application creates the schema on first start using `init_db()`.

**Table 5.** RDS security group rules.

| Security Group | Direction | Port | Source | Justification |
|---|---|---|---|---|
| `pdf-rag-rds-sg` | Inbound | 5432 | `pdf-rag-web-sg` | Web instances read/write application state |
| `pdf-rag-rds-sg` | Inbound | 5432 | `pdf-rag-worker-sg` | Workers write chunks and update processing status |
| `pdf-rag-rds-sg` | Outbound | All | `0.0.0.0/0` | Standard egress |

No other source can reach port 5432. The database is accessible only to web and worker instances within the VPC.

**Amazon S3**

The S3 bucket (`pdf-rag-uploads-14fab43a`) stores two categories of objects:

- `uploads/` — PDFs uploaded by users; S3 object-created events on this prefix trigger the processing pipeline
- `bootstrap/app.zip` — the application bundle, uploaded by Terraform and downloaded by each EC2 instance at launch

The bucket is configured with:
- All four public access block settings enabled (no public access under any circumstance)
- Server-side encryption using AES-256
- `force_destroy = true` for easy teardown in the lab environment

All access is performed using instance profile credentials. No bucket policy grants public read. The bucket is entirely private.

### 3.4 Event and Queue Resources

The event pipeline decouples PDF upload from processing as follows:

1. The Flask web app (`app.py`) uploads the PDF to S3 under `uploads/` and immediately records the document metadata in RDS. The HTTP response returns without waiting for processing.
2. The S3 bucket notification publishes an `s3:ObjectCreated:*` event (filtered to the `uploads/` prefix) to the SNS topic `pdf-rag-s3-upload-events`.
3. The SNS topic fans the event out to both SQS queues via two subscriptions with `raw_message_delivery = true`.
4. Each worker independently polls its queue and processes the event.

`raw_message_delivery = true` delivers the raw S3 event JSON directly to SQS, without an SNS envelope wrapper. The worker's `parse_s3_events_from_sqs_body()` function handles this format correctly (it checks for a `"Message"` key to detect SNS-wrapped format and falls back to direct parsing otherwise).

**Required resource policies for message delivery:**

- **SNS topic policy:** grants `SNS:Publish` to the S3 service principal (`s3.amazonaws.com`), conditioned on `aws:SourceArn` matching the uploads bucket ARN. This prevents other S3 buckets from publishing to the topic.
- **SQS queue policies (both queues):** grant `SQS:SendMessage` to the SNS service principal (`sns.amazonaws.com`), conditioned on `aws:SourceArn` matching the SNS topic ARN. This ensures only this topic can enqueue messages.

**Table 6.** SQS queue configuration.

| Parameter | Value | Justification |
|---|---|---|
| `VisibilityTimeout` | 300 s | Gives workers enough time to download and chunk a PDF before a message reappears |
| `ReceiveWaitTimeSeconds` | 20 s | Long polling reduces empty API responses and cost |
| Retention | 4 days (default) | Messages survive worker downtime for reprocessing |

### 3.5 Administrative Access

Worker instances and RDS have no public endpoints and no inbound rules for SSH (port 22) by default. Administrative access to private instances is achieved through **AWS Systems Manager (SSM) Session Manager**, which provides shell access via the SSM agent over HTTPS without requiring a bastion host or open SSH port.

The `LabInstanceProfile` grants the permissions required for SSM Session Manager (`ssm:UpdateInstanceInformation`, `ssmmessages:CreateControlChannel`, etc.). No key pair is assigned to the instances, and the web and worker security groups have no inbound port 22 rule. This eliminates the need for a bastion host and reduces the attack surface compared to a traditional SSH bastion approach.

---

## 4. Evidence of Successful Deployment

> **Note:** Add screenshots here before submission. Suggested screenshots:
> 1. ALB target group (`pdf-rag-tg-web`) showing the web instance with state `healthy`
> 2. Web application home page loaded at `http://pdf-rag-alb-1349794831.us-east-1.elb.amazonaws.com`
> 3. A PDF document detail page showing both processing runs with status `completed`
> 4. The query comparison page showing retrieved chunks side-by-side from both strategies

Key resource identifiers confirming the deployed system:

| Resource | Identifier |
|---|---|
| ALB DNS | `pdf-rag-alb-1349794831.us-east-1.elb.amazonaws.com` |
| S3 bucket | `pdf-rag-uploads-14fab43a` |
| RDS endpoint | `pdf-rag-postgres.cegiduvjp2rs.us-east-1.rds.amazonaws.com:5432` |
| SNS topic | `arn:aws:sns:us-east-1:453831380334:pdf-rag-s3-upload-events` |
| Fixed-size queue | `https://sqs.us-east-1.amazonaws.com/453831380334/pdf-rag-fixed-size` |
| Paragraph-aware queue | `https://sqs.us-east-1.amazonaws.com/453831380334/pdf-rag-paragraph-aware` |
| VPC | `vpc-0ffcfa08eca293100` |

---

## 5. Future Architecture Extension Discussion

### 5.1 Worker Auto-Scaling Based on Queue Depth

**Limitation addressed:** The current worker ASGs are fixed at `desired=1, min=1, max=1`. When multiple PDFs are uploaded concurrently, messages queue up and processing latency grows linearly. The architecture does not respond to increased workload.

**Architectural changes required:**

- Increase the `max_size` of each worker ASG (e.g., to 4).
- Add **Application Auto Scaling** target-tracking policies on each worker ASG, driven by a custom Amazon CloudWatch metric: `ApproximateNumberOfMessagesVisible` from each SQS queue. A reasonable target is one worker instance per N messages (e.g., N=3), so the ASG scales out as the backlog grows and scales in as it drains.
- Publish a per-instance backlog metric (messages ÷ running instances) to CloudWatch from a small Lambda or use the built-in SQS metric directly.

**New permissions and configuration values:**

- CloudWatch `PutMetricAlarm` for high/low queue depth alarms
- `autoscaling:PutScalingPolicy` for step or target-tracking policies on each worker ASG
- Increased IAM permissions for the ASG service role to call `cloudwatch:GetMetricData`

**Trade-offs:**

- Higher variable cost when bursts trigger scale-out; a cooldown period must be tuned to prevent over-scaling.
- Scale-in must be handled carefully: terminating a worker mid-processing would cause the SQS message to reappear and be processed twice. Instance protection during active processing (or a pre-termination lifecycle hook) would be required to prevent duplicate work.
- Adds operational complexity but directly addresses the throughput bottleneck and makes cost proportional to workload rather than fixed.

### 5.2 Multi-Region Deployment for High Availability

**Limitation addressed:** The entire deployment runs in a single AWS region (`us-east-1`). A regional outage would make the application fully unavailable. For a production service, the architecture must tolerate regional failures.

**Architectural changes required:**

- Deploy an identical VPC stack, ALB, ASG, and worker ASGs in a second region (e.g., `us-west-2`).
- Replace the single-AZ RDS instance with **Amazon Aurora PostgreSQL Global Database**, which maintains a primary writer cluster in `us-east-1` and a read replica cluster in `us-west-2`. During a regional failure, the secondary can be promoted to writer within minutes.
- Use **Amazon Route 53** with latency-based or health-check-based routing to direct users to the nearest healthy ALB endpoint.
- Enable **S3 Cross-Region Replication** to ensure PDFs uploaded in one region are available to workers in the other.
- Deploy SNS topics and SQS queues in both regions, with event routing logic to fan events to the correct regional queues.

**New permissions and configuration values:**

- Route 53 hosted zone, health checks, and latency routing records
- Aurora Global Database cluster ARN and secondary cluster in `us-west-2`
- S3 replication IAM role with `s3:ReplicateObject` permission
- Cross-region SQS queues and SNS subscriptions

**Trade-offs:**

- Significantly higher cost: Aurora Global Database pricing, cross-region data transfer, and duplicate compute resources.
- Aurora Global Database failover changes the writer endpoint, requiring application-level reconnection handling (connection pool reset or DNS propagation).
- Operational complexity increases substantially: failover runbooks, replication lag monitoring, and split-brain mitigation must all be addressed.

---

## 6. Alternative Serverless Design Discussion

The current architecture uses long-running EC2 worker instances that continuously poll SQS queues. An alternative is to replace the EC2 workers with **AWS Lambda functions** triggered directly by SQS event source mappings. In this design, Lambda is invoked automatically when messages arrive in each queue; no polling code, ASGs, or systemd services are required.

**Advantages of Lambda:**

- **No idle cost:** Lambda charges only for execution time (duration × memory). The current architecture pays for two `t3.small` instances (approximately $0.023/hour each) regardless of whether any PDFs are being processed. Lambda would cost nothing during idle periods.
- **Automatic scaling:** Lambda scales concurrency automatically with queue depth, up to the account concurrency limit, without any ASG or scaling policy configuration.
- **Operational simplicity:** No AMI management, user data scripts, or systemd configuration is required for the worker tier.

**Limitations and suitability concerns:**

1. **Execution time limit:** Lambda has a hard maximum timeout of 15 minutes. For large PDFs, text extraction (`pypdf`) and chunking may approach or exceed this limit, causing the function to timeout. The SQS message would then reappear on the queue and be retried, potentially causing duplicate processing. The current EC2 workers have no execution time constraint. This is the most significant concern for this application.

2. **Package size:** The application dependencies (`scikit-learn`, `pypdf`, `psycopg[binary]`) collectively exceed the 50 MB Lambda deployment package limit. A Lambda container image (up to 10 GB) or Lambda layer would be required, adding build pipeline complexity.

3. **Ephemeral storage:** Lambda provides up to 10 GB of ephemeral `/tmp` storage. Downloading a large PDF, holding it in memory for text extraction, and writing chunks to RDS must all fit within available memory (up to 10 GB). EC2 instances with local disk have no such practical constraint.

4. **RDS connectivity:** Lambda functions connecting to RDS must be deployed inside a VPC, requiring subnet and security group configuration. While modern Lambda uses the Hyperplane ENI model (reducing cold-start penalty from VPC attachment), this adds network configuration complexity and means Lambda is no longer trivially stateless.

5. **Cold starts:** Lambda functions that have been idle experience cold starts on first invocation, introducing additional latency. For batch PDF processing this is minor but adds unpredictability.

**Conclusion:** Lambda is technically feasible for this application if PDF sizes are small and individual processing times reliably remain below 15 minutes. For a general-purpose PDF processing service where document sizes and complexity are unpredictable, the EC2 worker architecture is more robust. Lambda would become the preferred choice if the chunking task were decomposed into smaller, time-bounded steps (e.g., a separate Lambda for download, extraction, and storage), but this would significantly increase architectural complexity. The current EC2-based design is the more pragmatic choice given the constraints of this application.

---

## 7. Summary and Lessons Learned

This deployment implements a fully event-driven, decoupled PDF processing architecture on AWS. The web tier handles user-facing requests behind an ALB-fronted ASG; S3 stores uploaded PDFs; SNS fans S3 object-created events to two SQS queues; dedicated worker instances each consume one queue and write results to RDS PostgreSQL; all resources run within a custom VPC with public/private subnet separation enforced by security group rules.

**Key challenges encountered:**

The most significant deployment issue was a user data script failure caused by `pip3 install --upgrade pip` on Amazon Linux 2023. On this operating system, pip is installed via RPM and does not include a RECORD file, which pip requires to uninstall itself. The upgrade command therefore failed with `ERROR: Cannot uninstall pip 21.3.1, RECORD file not found`. Because the user data script ran with `set -euxo pipefail`, this failure aborted the entire script before the application was installed or the systemd service was configured. The EC2 instance started with nothing listening on port 5000, causing ALB health checks to fail after the grace period and the ASG to enter a continuous replacement loop.

The fix was to remove the redundant pip upgrade step and use `python3 -m pip install -r requirements.txt` directly, which installs packages into the location expected by the system Python interpreter (`/usr/bin/python3`) without any uninstall step.

A secondary lesson is the importance of setting an appropriate health check grace period. The default 300-second grace period is insufficient for `t3.small` instances that must install `scikit-learn` (a large package) from scratch. Increasing the grace period to 600 seconds ensures that health checks only begin after user data has had sufficient time to complete.

---

## AI Usage Acknowledgement

Claude Code (Anthropic, model `claude-sonnet-4-6`) was used during this assignment to assist with diagnosing the 502 Bad Gateway error, identifying the root cause of the user data script failure, suggesting fixes to the Terraform configuration, and improving the structure and clarity of this report. All AWS resources, Terraform configurations, architectural decisions, and resource identifiers described in this report reflect the actual deployed system as implemented and verified by the student.

---

*Report prepared for COMP5349 Cloud Computing, Semester 1 2026. School of Computer Science, The University of Sydney.*
