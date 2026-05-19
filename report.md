# COMP5349 Cloud Computing — Assignment 2: AWS Project
## Deployment Report

**Student:** Muhammad Naufal Azwar  
**SID:** [Your SID]  
**Date:** 19 May 2026  

---

## 1. Introduction

This report describes the deployment of an event-driven PDF retrieval-augmented generation (RAG) comparison application on Amazon Web Services. The application allows users to upload PDF documents through a web interface and compare two text chunking strategies—fixed-size and paragraph-aware—by issuing retrieval queries against the generated chunks using TF-IDF cosine similarity.

The key architectural decision is decoupling the HTTP upload request from the chunking work. The web tier writes PDFs to Amazon S3, an S3 event notification fans out through Amazon SNS to two SQS queues, and two dedicated EC2 worker instances each consume one queue independently. Application state and results are persisted in Amazon RDS PostgreSQL. All infrastructure is managed with Terraform inside a custom VPC across two availability zones in `us-east-1`.

---

## 2. Architecture Diagram

> **Replace this with a draw.io diagram before submission.**

```
                    ┌─────────────────────────────────────────────────────────────────────────────────────────────┐
  ① HTTP :80        │  AWS Cloud  (us-east-1)                                                                     │
  User/Browser      │                                                                                             │
      │             │  ┌──────────────────────────────────────────────────────────────────────────────────────┐  │
      │             │  │  VPC  vpc-0ffcfa08eca293100  (10.0.0.0/16)                                          │  │
      ▼             │  │                                                                                      │  │
 [Internet]         │  │  ┌───────────────────────────────────────────────────────────────────────────────┐  │  │
      │             │  │  │  Public Subnets                                                                │  │  │
      ▼             │  │  │                                                                                │  │  │
[Internet Gateway]  │  │  │  ┌───────────────────────────────┐  ┌───────────────────────────────┐        │  │  │
      │             │  │  │  │  AZ-1                          │  │  AZ-2                          │        │  │  │
      │             │  │  │  │  subnet-0bb725988acfe1004      │  │  subnet-08ea15a91f68f5857      │        │  │  │
      │             │  │  │  │  10.0.1.0/24                  │  │  10.0.2.0/24                  │        │  │  │
      │             │  │  │  │                               │  │                               │        │  │  │
      │             │  │  │  │  ┌─────────────────────────┐  │  │                               │        │  │  │
      │             │  │  │  │  │   NAT Gateway            │  │  │                               │        │  │  │
      │             │  │  │  │  │   (pdf-rag-nat-eip)      │  │  │                               │        │  │  │
      │             │  │  │  │  └────────────┬────────────┘  │  │                               │        │  │  │
      │             │  │  │  └───────────────┼───────────────┘  └───────────────────────────────┘        │  │  │
      │             │  │  │                 │ outbound only                                               │  │  │
      │             │  │  │  ┌──────────────────────────────────────────────────────────────────────┐    │  │  │
      └─────────────┼──┼──┼─▶│  Application Load Balancer  (pdf-rag-alb)                           │    │  │  │
                    │  │  │  │  Scheme: internet-facing   Security Group: pdf-rag-alb-sg            │    │  │  │
                    │  │  │  │  Listener: HTTP :80  ──▶  Target Group pdf-rag-tg-web  ──▶  :5000   │    │  │  │
                    │  │  │  │  Health check: GET /  expect 200  grace period: 600s                 │    │  │  │
                    │  │  │  └──────────────────────────────┬───────────────────────────────────────┘    │  │  │
                    │  │  └─────────────────────────────────┼───────────────────────────────────────────┘  │  │
                    │  │                      ② HTTP :5000  │                                              │  │
                    │  │  ┌──────────────────────────────────────────────────────────────────────────────┐ │  │
                    │  │  │  Private Subnets                                                              │ │  │
                    │  │  │  ┌─────────────────────────────────────────┐  ┌────────────────────────────┐  │ │  │
                    │  │  │  │  AZ-1                                    │  │  AZ-2                       │  │ │  │
                    │  │  │  │  subnet-010e15d4f86ad319a                │  │  subnet-0ca226dfa20288213   │  │ │  │
                    │  │  │  │  10.0.11.0/24                           │  │  10.0.12.0/24              │  │ │  │
                    │  │  │  │                                          │  │                            │  │ │  │
                    │  │  │  │  ┌──────────────────────────────────┐   │  │                            │  │ │  │
                    │  │  │  │  │  Auto Scaling Group              │   │  │                            │  │ │  │
                    │  │  │  │  │  pdf-rag-asg-web                 │   │  │                            │  │ │  │
                    │  │  │  │  │  desired=1  min=1  max=2         │   │  │                            │  │ │  │
                    │  │  │  │  │  ┌────────────────────────────┐  │   │  │                            │  │ │  │
                    │  │  │  │  │  │  EC2  t3.small  AL2023     │◀─┼───┼──┘  (spans both AZs)         │  │ │  │
                    │  │  │  │  │  │  app.py (Flask :5000)      │  │   │                            │  │ │  │
                    │  │  │  │  │  │  SG: pdf-rag-web-sg        │  │   │                            │  │ │  │
                    │  │  │  │  │  │  IAM: LabInstanceProfile   │  │   │                            │  │ │  │
                    │  │  │  │  │  └──────┬─────────────────────┘  │   │                            │  │ │  │
                    │  │  │  │  └─────────┼───────────────────────┘   │                            │  │ │  │
                    │  │  │  │            │③ PutObject uploads/        │                            │  │ │  │
                    │  │  │  │            │⑨ SELECT (read results)     │                            │  │ │  │
                    │  │  │  │            │                             │                            │  │ │  │
                    │  │  │  │  ┌─────────────────────────────────┐   │                            │  │ │  │
                    │  │  │  │  │  Auto Scaling Group             │   │                            │  │ │  │
                    │  │  │  │  │  pdf-rag-worker-fixed           │   │                            │  │ │  │
                    │  │  │  │  │  desired=1  min=1  max=1        │   │                            │  │ │  │
                    │  │  │  │  │  ┌────────────────────────────┐ │   │                            │  │ │  │
                    │  │  │  │  │  │  EC2  t3.small  AL2023     │ │   │                            │  │ │  │
                    │  │  │  │  │  │  worker_fixed_size.py      │ │   │                            │  │ │  │
                    │  │  │  │  │  │  SG: pdf-rag-worker-sg     │ │   │                            │  │ │  │
                    │  │  │  │  │  │  IAM: LabInstanceProfile   │ │   │                            │  │ │  │
                    │  │  │  │  │  └────────────────────────────┘ │   │                            │  │ │  │
                    │  │  │  │  └─────────────────────────────────┘   │                            │  │ │  │
                    │  │  │  │           ⑥ poll  ⑦ GetObject  ⑧ INSERT│                            │  │ │  │
                    │  │  │  │  ┌─────────────────────────────────┐   │                            │  │ │  │
                    │  │  │  │  │  Auto Scaling Group             │   │                            │  │ │  │
                    │  │  │  │  │  pdf-rag-worker-paragraph       │   │                            │  │ │  │
                    │  │  │  │  │  desired=1  min=1  max=1        │   │                            │  │ │  │
                    │  │  │  │  │  ┌────────────────────────────┐ │   │                            │  │ │  │
                    │  │  │  │  │  │  EC2  t3.small  AL2023     │ │   │                            │  │ │  │
                    │  │  │  │  │  │  worker_paragraph_aware.py │ │   │                            │  │ │  │
                    │  │  │  │  │  │  SG: pdf-rag-worker-sg     │ │   │                            │  │ │  │
                    │  │  │  │  │  │  IAM: LabInstanceProfile   │ │   │                            │  │ │  │
                    │  │  │  │  │  └────────────────────────────┘ │   │                            │  │ │  │
                    │  │  │  │  └─────────────────────────────────┘   │                            │  │ │  │
                    │  │  │  │           ⑥ poll  ⑦ GetObject  ⑧ INSERT│                            │  │ │  │
                    │  │  │  │  ┌──────────────────────────────────────────────────────────────┐  │ │  │
                    │  │  │  │  │  Amazon RDS PostgreSQL 15                                    │  │ │  │
                    │  │  │  │  │  Identifier: pdf-rag-postgres                                │  │ │  │
                    │  │  │  │  │  Instance: db.t3.micro   Storage: 20 GB gp3                 │  │ │  │
                    │  │  │  │  │  DB: pdf_rag   User: pdfadmin                               │  │ │  │
                    │  │  │  │  │  Subnet group: pdf-rag-db-subnets (AZ-1 + AZ-2)             │  │ │  │
                    │  │  │  │  │  publicly_accessible = false                                 │  │ │  │
                    │  │  │  │  │  SG: pdf-rag-rds-sg  (port 5432 from web + worker SGs only) │  │ │  │
                    │  │  │  │  └──────────────────────────────────────────────────────────────┘  │ │  │
                    │  │  │  └──────────────────────────────────────────┘  └────────────────────────┘  │ │  │
                    │  │  └────────────────────────────────────────────────────────────────────────────┘ │  │
                    │  └──────────────────────────────────────────────────────────────────────────────────┘  │
                    │                                                                                         │
                    │  ┌─────────────────────────┐   ┌──────────────────────────────┐                        │
                    │  │  Amazon S3               │   │  Amazon SNS                  │                        │
                    │  │  pdf-rag-uploads-14fab43a│   │  pdf-rag-s3-upload-events    │                        │
                    │  │  Region: us-east-1        │   │  arn:aws:sns:us-east-1:      │                        │
                    │  │  Encryption: AES-256      │   │  453831380334:pdf-rag-       │                        │
                    │  │  Public access: blocked   │   │  s3-upload-events            │                        │
                    │  │                           │   │                              │                        │
                    │  │  uploads/  ─④─▶ SNS ──────┼───┘      ⑤ fan-out             │                        │
                    │  │  bootstrap/               │              │          │         │                        │
                    │  └─────────────────────────┘               ▼          ▼         │                        │
                    │                              ┌─────────────────┐  ┌─────────────────┐                    │
                    │                              │  Amazon SQS      │  │  Amazon SQS      │                    │
                    │                              │  pdf-rag-        │  │  pdf-rag-        │                    │
                    │                              │  fixed-size      │  │  paragraph-aware │                    │
                    │                              │  VisTimeout: 300s│  │  VisTimeout: 300s│                    │
                    │                              │  LongPoll: 20s   │  │  LongPoll: 20s   │                    │
                    │                              │  ⑥◀─ worker poll │  │  ⑥◀─ worker poll │                    │
                    │                              └─────────────────┘  └─────────────────┘                    │
                    └─────────────────────────────────────────────────────────────────────────────────────────┘

Data Flow:
  ① User ──HTTP :80──▶ Internet Gateway ──▶ ALB (public subnet)
  ② ALB ──HTTP :5000──▶ Web EC2 Flask (private subnet, via target group)
  ③ Web EC2 ──s3:PutObject──▶ S3  uploads/<timestamp>_<uuid>_<filename>.pdf
  ④ S3 ──ObjectCreated event (prefix: uploads/)──▶ SNS topic
  ⑤ SNS ──raw fan-out──▶ SQS pdf-rag-fixed-size  AND  SQS pdf-rag-paragraph-aware
  ⑥ Worker EC2 ──sqs:ReceiveMessage (long-poll 20s)──▶ SQS (each worker its own queue)
  ⑦ Worker EC2 ──s3:GetObject──▶ S3  (download PDF for processing)
  ⑧ Worker EC2 ──TCP 5432──▶ RDS  (INSERT chunks, UPDATE processing_runs status)
  ⑨ Web EC2 ──TCP 5432──▶ RDS  (SELECT documents, chunks, retrieval_results)
  ⑩ Web & Worker EC2 ──outbound via NAT Gateway──▶ S3/SQS/SSM service endpoints
```

**Figure 1.** Architecture of the deployed PDF RAG comparison application.

---

## 3. Web Application Deployment Description

### 3.1 Web Tier and Load Balancer

The Flask web application (`app.py`) runs on port 5000 on `t3.small` Amazon Linux 2023 EC2 instances managed by the Auto Scaling Group `pdf-rag-asg-web` (desired=1, min=1, max=2). Instances are placed in the **private subnets** (`10.0.11.0/24`, `10.0.12.0/24`) with no public IP, making them unreachable directly from the internet.

The **Application Load Balancer** (`pdf-rag-alb`) sits in the **public subnets** (`10.0.1.0/24`, `10.0.2.0/24`) as the sole public entry point. Its HTTP listener on port 80 forwards requests to the target group `pdf-rag-tg-web` on port 5000. ELB health checks poll `GET /` expecting HTTP 200 with a 600-second grace period to allow time for dependency installation on new instances.

At launch, a user data script downloads the application bundle from S3, installs Python dependencies via `python3 -m pip install`, writes environment variables (`AWS_REGION`, `S3_BUCKET_NAME`, `DATABASE_URL`) to `/etc/sysconfig/pdf-rag`, and starts the `pdf-rag-web` systemd service. The `LabInstanceProfile` is used for instance IAM credentials (AWS Academy does not permit custom role creation).

**Table 1.** Security group rules for all tiers.

| Security Group | Inbound Port | Source | Purpose |
|---|---|---|---|
| `pdf-rag-alb-sg` | 80 | `0.0.0.0/0` | HTTP from all clients |
| `pdf-rag-web-sg` | 5000 | `pdf-rag-alb-sg` | Flask from ALB only |
| `pdf-rag-worker-sg` | — | — | No inbound (workers pull from SQS) |
| `pdf-rag-rds-sg` | 5432 | `pdf-rag-web-sg` | DB access from web tier |
| `pdf-rag-rds-sg` | 5432 | `pdf-rag-worker-sg` | DB access from worker tier |

All security groups allow all outbound traffic so instances can reach S3, SQS, RDS, and SSM endpoints. The ALB ingress is open to `0.0.0.0/0`, which is broader than strictly required but necessary for a demonstration environment with no fixed client IP.

### 3.2 Worker Tier

Two separate ASGs each run one `t3.small` worker instance (desired=1, min=1, max=1) in the **private subnets**, using EC2 health checks so they are never registered with the ALB:

| ASG | Worker Script | Queue |
|---|---|---|
| `pdf-rag-worker-fixed` | `worker_fixed_size.py` | `pdf-rag-fixed-size` |
| `pdf-rag-worker-paragraph` | `worker_paragraph_aware.py` | `pdf-rag-paragraph-aware` |

Each worker runs as a `systemd` service, continuously long-polling its SQS queue (`WaitTimeSeconds=20`). On receiving a message it downloads the PDF from S3, extracts text with `pypdf`, applies the chunking strategy, writes results to RDS, and deletes the message. Failed messages remain on the queue and reappear after the visibility timeout (300 s) for reprocessing. Workers reach S3 and SQS endpoints via the **NAT Gateway**, which provides outbound internet access from private subnets without exposing any inbound port.

### 3.3 Database and Storage

**Amazon RDS PostgreSQL 15** (`pdf-rag-postgres`, `db.t3.micro`, 20 GB gp3) is deployed in a DB subnet group spanning both private subnets with `publicly_accessible = false`. No public endpoint is assigned. The database connection string is injected into instances as `DATABASE_URL` at launch. The schema (five tables: `documents`, `processing_runs`, `chunks`, `retrieval_queries`, `retrieval_results`) is created automatically by the web app on first start via `init_db()`. Only the web and worker security groups can reach port 5432.

**Amazon S3** (`pdf-rag-uploads-14fab43a`) stores uploaded PDFs under `uploads/` and the application bootstrap archive under `bootstrap/app.zip`. The bucket has all public access blocked and AES-256 server-side encryption enabled. All access uses instance profile credentials; no public read policy is set.

### 3.4 Event and Queue Resources

When a PDF is uploaded, the Flask app writes it to S3 under `uploads/` and records metadata in RDS immediately, then returns the HTTP response without waiting for processing. The pipeline then proceeds:

1. The S3 bucket notification publishes `s3:ObjectCreated:*` events (prefix `uploads/`) to the SNS topic `pdf-rag-s3-upload-events`.
2. SNS fans the event out to both SQS queues via subscriptions with `raw_message_delivery = true`, delivering the raw S3 event JSON without an SNS envelope.
3. Each worker polls its own queue, parses the S3 object key, and processes the PDF independently.

The SNS topic policy permits `SNS:Publish` only from the S3 service principal for the specific uploads bucket ARN. Each SQS queue policy permits `SQS:SendMessage` only from the SNS topic ARN. These conditions prevent unauthorised event injection.

### 3.5 Administrative Access

Private instances have no public IP and no SSH port open. Administrative shell access is provided by **AWS Systems Manager Session Manager**, which tunnels over HTTPS using the SSM agent. The `LabInstanceProfile` includes the required SSM permissions. No bastion host or key pair is needed, which reduces attack surface compared to a traditional SSH bastion.

---

## 4. Evidence of Successful Deployment

> **Add screenshots here before submission:** (1) ALB target group showing web instance as `healthy`; (2) web application home page; (3) document detail page with both processing runs `completed`; (4) query comparison showing chunks side-by-side.

| Resource | Identifier |
|---|---|
| ALB DNS | `pdf-rag-alb-1349794831.us-east-1.elb.amazonaws.com` |
| S3 bucket | `pdf-rag-uploads-14fab43a` |
| RDS endpoint | `pdf-rag-postgres.cegiduvjp2rs.us-east-1.rds.amazonaws.com:5432` |
| SNS topic | `arn:aws:sns:us-east-1:453831380334:pdf-rag-s3-upload-events` |
| SQS fixed-size | `https://sqs.us-east-1.amazonaws.com/453831380334/pdf-rag-fixed-size` |
| SQS paragraph-aware | `https://sqs.us-east-1.amazonaws.com/453831380334/pdf-rag-paragraph-aware` |

---

## 5. Future Architecture Extension Discussion

### 5.1 Worker Auto-Scaling Based on Queue Depth

The current worker ASGs are fixed at one instance each. When many PDFs are uploaded concurrently, the SQS backlog grows and processing latency increases linearly.

To address this, the worker ASG `max_size` would be increased (e.g., to 4) and an **Application Auto Scaling** target-tracking policy added to each ASG, driven by the CloudWatch metric `ApproximateNumberOfMessagesVisible` for the corresponding queue. When the backlog exceeds a threshold (e.g., 5 messages per instance), the ASG scales out; it scales in as the queue drains.

New requirements include CloudWatch alarms per queue and IAM permissions for `cloudwatch:GetMetricData`. The main trade-off is that scale-in must be handled carefully: terminating a worker mid-processing would cause the SQS message to reappear and be processed twice. An ASG lifecycle hook or instance protection during active processing would prevent duplicate work. This extension makes cost proportional to workload but adds operational complexity.

### 5.2 Multi-Region High Availability

The current single-region deployment (`us-east-1`) is fully unavailable during a regional outage. To tolerate regional failures, an identical VPC stack would be deployed in a second region (e.g., `us-west-2`) and **Amazon Aurora PostgreSQL Global Database** would replace the single RDS instance, providing cross-region replication with automatic failover promotion. **Amazon Route 53** latency-based routing would direct users to the nearest healthy ALB, and **S3 Cross-Region Replication** would ensure PDFs uploaded in one region are accessible to workers in the other.

This introduces significantly higher cost (Aurora Global Database, duplicate compute, cross-region data transfer) and operational complexity (failover runbooks, writer endpoint changes during promotion, replication lag monitoring). It is the correct trade-off for a production service with strict availability requirements but unnecessary for the current demonstration scale.

---

## 6. Alternative Serverless Design Discussion

The EC2 workers could be replaced with **AWS Lambda functions** triggered by SQS event source mappings. Lambda would be invoked automatically when messages arrive, eliminating polling code, ASGs, and systemd configuration. The cost model would shift from fixed (two `t3.small` instances always running at ~$0.023/hour each) to per-invocation, which is cheaper during idle periods.

However, Lambda introduces constraints that make it a poor fit for this specific workload. The hard 15-minute execution timeout is the most significant concern: large PDFs may require more time for text extraction and chunking, and a timeout would leave the SQS message to reappear and potentially cause duplicate processing. Additionally, the application dependencies (`scikit-learn`, `pypdf`, `psycopg[binary]`) exceed the 50 MB Lambda deployment package limit, requiring a container image. Lambda functions connecting to RDS must also be VPC-attached, adding subnet and security group configuration and partially negating the operational simplicity advantage.

Lambda would be suitable if PDFs were small and processing times predictable, or if the pipeline were decomposed into smaller time-bounded steps. For a general-purpose PDF processor with variable document sizes, the EC2 worker model is more robust and operationally straightforward. The EC2 approach also requires no changes to the existing worker scripts, while Lambda would require wrapping the worker logic in a Lambda handler and managing deployment packaging.

---

## 7. Summary and Lessons Learned

This deployment implements a fully event-driven PDF processing system on AWS. The web tier serves requests through an ALB-fronted ASG; S3 stores PDFs; SNS fans S3 upload events to two SQS queues; dedicated worker instances process each queue and write results to RDS; all resources are confined to a custom VPC with public/private subnet separation enforced by security group rules.

The primary deployment challenge was a user data script failure caused by `pip3 install --upgrade pip` on Amazon Linux 2023. Since pip is installed via RPM on this OS, it lacks the RECORD file pip requires to uninstall itself, causing the command to fail. With `set -euxo pipefail` active, the entire script aborted before Flask was installed or the systemd service configured, leaving nothing listening on port 5000 and triggering a continuous ASG replacement loop. The fix was to remove the pip upgrade and use `python3 -m pip install` directly. A secondary lesson was that the health check grace period must account for full user data execution time; 600 seconds is required for `scikit-learn` installation on a `t3.small` instance.

---

## AI Usage Acknowledgement

Claude Code (Anthropic, `claude-sonnet-4-6`) was used to assist with diagnosing the 502 Bad Gateway error, identifying the root cause of the user data script failure, suggesting Terraform fixes, and improving the clarity of this report. All AWS resources, configurations, and decisions described reflect the actual deployed system as implemented and verified by the student.

---

*COMP5349 Cloud Computing, Semester 1 2026 — School of Computer Science, The University of Sydney.*
