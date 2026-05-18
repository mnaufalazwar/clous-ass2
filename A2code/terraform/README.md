# Terraform — COMP5349 Assignment 2 (3 EC2 layout)

This stack builds:

- **Custom VPC** with 2 public subnets (ALB, NAT) and 2 private subnets (web ASG, worker ASGs, RDS).
- **Application Load Balancer** → **Auto Scaling Group** with **1× web** EC2 (default) running `app.py` on port **5000**.
- **Two worker Auto Scaling Groups** (1 instance each by default): `worker_fixed_size.py` and `worker_paragraph_aware.py`.
- **S3** bucket for PDFs under `uploads/` plus a **bootstrap** zip of `../aws` for first-boot install.
- **SNS** topic + **two SQS queues** (raw delivery) wired from **S3 event notifications** on `uploads/`.
- **RDS PostgreSQL** for application state.

## Prerequisites

- [Terraform](https://www.terraform.io/downloads) ≥ 1.5
- AWS credentials with rights to create VPC, EC2, ELB, RDS, S3, SNS, SQS, IAM, etc. (Learner Lab is fine if limits allow `db.t3.micro` and instance types you choose).

**AWS Academy:** Services are only allowed in **`us-east-1`** and **`us-west-2`**. The Terraform default is **`us-east-1`**. If your lab account is tied to the other region, set `aws_region = "us-west-2"` in `terraform.tfvars`.

**AWS Academy IAM:** Vocareum student sessions often **cannot** call `iam:CreateRole` / attach custom policies. If `terraform apply` fails with `AccessDenied` on IAM, set **`existing_ec2_instance_profile_name`** in `terraform.tfvars` to an **instance profile that already exists** in the account (for example one shown under **IAM → Instance profiles**, or in the **EC2 launch instance** wizard). Terraform will then **skip** creating `pdf-rag-web-ec2` / `pdf-rag-worker-ec2` roles and attach that profile to all instances. That profile must still allow your app to use **S3, SQS, SSM**, etc. (many lab profiles are permissive; confirm in your course materials.)

### Using a named profile (e.g. `[academy]`)

Either set **`aws_profile = "academy"`** in `terraform.tfvars`, or for a one-off shell session:

```bash
export AWS_PROFILE=academy
```

If you use `terraform.tfvars`, you can leave `AWS_PROFILE` unset; the provider will use that profile for every Terraform command in this directory.

## Usage

```bash
cd A2code/terraform
terraform init
terraform plan
terraform apply
```

After apply:

1. Wait several minutes for **RDS** and **first-boot** `user_data` (pip can take time).
2. Open **`terraform output alb_dns_name`** in a browser.
3. Use **Session Manager** (recommended) or optional **SSH** if you set `ssh_ingress_cidr_blocks` in `terraform.tfvars`.

Logs on instances:

- `/var/log/user-data-web.log`
- `/var/log/user-data-worker.log`
- `journalctl -u pdf-rag-web.service -f` / `journalctl -u pdf-rag-worker.service -f`

## Configuration

Copy the example and edit:

```bash
cp terraform.tfvars.example terraform.tfvars
```

## Updating application code

`terraform apply` rebuilds `../aws` into `bootstrap/app.zip` when sources change. To roll instances with the new launch template version you can **instance refresh** on each ASG in the console, or terminate instances and let ASG replace them.

## Cost notes

This includes a **NAT Gateway** (hourly + data charges). For the assignment you can justify NAT for private outbound (pip, AWS APIs). If your budget is tight, consider documenting a NAT-less alternative (not implemented here).

## Destroy

```bash
terraform destroy
```

RDS uses `skip_final_snapshot = true` for lab convenience.
