# Guess my drawing

Draw on your phone, a neural network guesses what it is. The point of this repository is not the model:
it is **how a model gets to people's phones, again and again, without fear**. Every `git push` to `main`
is tested, and only a version that passes the tests is deployed to AWS, with no command typed on AWS.

- **v1** is a student project from 2022: a small CNN trained on MNIST (98.4% on the test set). It only knows
  the digits 0 to 9. Draw a cat and it will still answer with a digit, at about 99% confidence.
- **v2** is a ready-made model that knows 345 doodles ([Xenova/quickdraw-mobilevit-small](https://huggingface.co/Xenova/quickdraw-mobilevit-small),
  trained on Quick, Draw! data). It does not know digits.
- **v0** is v1 before any training: same layers, random weights. It exists to show the pipeline refusing a bad model.

`config.json` chooses which version is baked into the image: `{ "model": "v1" }`.

What each version answers for the same hand-drawn cat (`tests/samples.py`):

| Version | Answer for the cat | Quality gate |
|---|---|---|
| v0, random weights | "6", 41% | **refused**: 1 of 10 digits right |
| v1, digits (2022) | "0", 99.3% | passes: 10 of 10 digits |
| v2, 345 doodles | "cat", 94% | passes: 7 of 7 doodles (cat 94%, house 53%, sun 100%, star 100%, smiley face 92%, envelope 93%, ladder 100%) |

v1 is very sure and completely wrong: confidence is not correctness, which is why the gate tests answers.

## How it fits together

```mermaid
flowchart LR
    dev[You: git push] --> gh
    subgraph gh[GitHub Actions]
        test[test: pytest + quality gate] -->|only if green| deploy[deploy: build, push, terraform apply]
    end
    deploy -->|image tagged with the commit| ecr[(Amazon ECR)]
    deploy -->|terraform apply -var image_tag=commit| ecs
    subgraph aws[AWS, eu-west-3]
        ecr --> ecs[ECS Express Mode: HTTPS load balancer + 1 Fargate task]
    end
    phones[Phones in the room] -->|https://...ecs.eu-west-3.on.aws| ecs
```

GitHub proves who it is to AWS with a short-lived token (OIDC), so no AWS key is stored anywhere.

The infrastructure is code too (Terraform), in two layers:
- `infra/bootstrap`: what rarely changes and what the pipeline must not touch (its own permissions). Applied once,
  by a person. Free or almost free.
- `infra/app`: the running app (the Express Mode service and its log group). Applied by the pipeline on every push:
  if nothing exists it creates everything, if only the commit changed it only deploys the new image.

| File | Role |
|---|---|
| `app.py` | API and pages: `/` to draw, `/live` for the QR code and the live accuracy, `/health` for the version and commit |
| `model.py` | Loads a model version and makes a guess |
| `preprocess.py` | Turns pen strokes into the 28x28 image the model expects |
| `config.json` | Which model version goes into the image |
| `models/` | Every version: the ONNX file, and the labels and image settings the model expects |
| `static/` | The two web pages |
| `tests/` | The tests, including the **quality gate**: a model that fails on its own labels is refused |
| `Dockerfile` | The image: Python, the dependencies, the model, and the commit it was built from |
| `.github/workflows/deploy.yml` | The pipeline: `test` on every push, `deploy` on `main` if the tests pass |
| `infra/bootstrap/main.tf` | One-time setup: Terraform state bucket, ECR repository, the two ECS roles, the GitHub deploy role |
| `infra/bootstrap/terraform.tfvars` | Your GitHub repository's identity, as GitHub puts it in its tokens |
| `infra/app/main.tf` | The running app: the Express Mode service (image tag as a variable) and its log group |
| `infra/*/.terraform.lock.hcl` | The exact provider version Terraform uses, the same on every machine |
| `tools/make_v0.py` | Makes v0 (needs `pip install onnx`) |
| `tools/get_v2.py` | Downloads v2 and picks the image settings that work best on seven sample doodles |
| `tools/export_v1.py` | Converts the original PyTorch weights of v1 to ONNX (needs `torch` and `onnx`) |
| `RUNBOOK.md` | The live demo: the story, what to open, the exact commands, the measured times |

## Prerequisites

- Docker (with `buildx`, included in Docker Desktop and recent Docker Engine)
- Python 3.13 (3.12 works too) to run the tests
- For the deployment: an AWS account, [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html),
  the [GitHub CLI](https://cli.github.com/) (`gh auth login`), [Terraform](https://developer.hashicorp.com/terraform/install)
  1.10 or newer, `jq` and `curl`

## Run it on your laptop

    docker build -t guess-my-drawing .
    docker run --rm -p 8000:8000 guess-my-drawing

Open http://localhost:8000 and http://localhost:8000/live. The commit shows as `dev`: only the pipeline
passes the real one, with `--build-arg GIT_SHA=...`.

The QR code on `/live` contains the address you opened the page with. On `localhost` a phone cannot reach
it, because there `localhost` means the phone itself. Once deployed, the same page shows a code that works.

Run the tests:

    python -m venv .venv && . .venv/bin/activate
    pip install -r requirements.txt pytest httpx
    pytest -v

Try the quality gate: set `config.json` to `v0` and run `pytest` again. One test fails with
`only 1/10 recognised`. With `v1` (10/10) and `v2` (7/7 doodles) everything passes.

## One-time setup: AWS and GitHub

Everything runs in **eu-west-3 (Paris)**. You need a **default VPC** there (every account has one unless it
was deleted; if `aws ec2 describe-vpcs --filters Name=isDefault,Values=true --region eu-west-3` shows nothing,
run `aws ec2 create-default-vpc --region eu-west-3`).

1. **Check which AWS account you are using.** Everything below creates resources in it.

       aws sts get-caller-identity

2. **Create the GitHub repository and push the code.** Deployment is off until the repository variable
   `DEPLOY_ENABLED` is `true`, so this first push only runs the tests:

       gh repo create guess-my-drawing --public --source . --push

3. **Tell AWS which GitHub repository to trust.** GitHub's token contains a `sub` claim saying which repository
   and branch is asking. Repositories created after 15 July 2026 use numeric IDs in it, so ask GitHub for the
   exact prefix and put it in `infra/bootstrap/terraform.tfvars`:

       gh api repos/OWNER/guess-my-drawing/actions/oidc/customization/sub --jq .sub_claim_prefix
       # for example repo:OWNER@12345/guess-my-drawing@67890

4. **Create the AWS side (bootstrap):**

       terraform -chdir=infra/bootstrap init
       terraform -chdir=infra/bootstrap apply

   If your account has no GitHub OIDC provider yet, add `-var create_github_oidc_provider=true` to `apply`.
   Otherwise Terraform only reads the existing one and never changes or deletes it. It creates:
   - the S3 bucket `guess-my-drawing-tfstate-<account id>`, where the pipeline keeps the state of `infra/app`
     (versioned, so a broken state can be recovered);
   - the ECR repository `guess-my-drawing`, where images are stored;
   - `guess-my-drawing-task-execution` (policy `AmazonECSTaskExecutionRolePolicy`): ECS uses it to pull the image
     and write the logs;
   - `guess-my-drawing-infrastructure` (policy `AmazonECSInfrastructureRoleforExpressGatewayServices`): Express
     Mode uses it to create the load balancer, certificate, security groups and scaling for you;
   - `guess-my-drawing-deploy`, the role GitHub Actions uses. It trusts **only the `main` branch of this
     repository**. It may push to this one ECR repository, read and write the state of `infra/app`, manage this
     one service and its log group, and pass the two ECS roles to ECS. It has **no IAM rights**, so a commit
     cannot give the pipeline more power.

   Its own state (`infra/bootstrap/terraform.tfstate`) stays on your laptop and out of git.

5. **Give GitHub the deploy role and turn the pipeline on:**

       gh secret set AWS_DEPLOY_ROLE_ARN --body "$(terraform -chdir=infra/bootstrap output -raw deploy_role_arn)"
       gh variable set DEPLOY_ENABLED --body true

   The ARN is a secret so it never appears in the public logs (it contains your account ID). It is not a
   password: only a token from `main` of this repository can use the role.

## First deployment

Push anything to `main`, or click **Run workflow** in the Actions tab. The pipeline builds and pushes the image,
then `terraform apply` finds no service in the state and creates it: an **ECS Express Mode** service with port
8000, health check `/health`, 1 vCPU, 2 GB and exactly 1 task (the votes live in the memory of that one task).
Express Mode creates the HTTPS load balancer, certificate and security groups for you.

The URL is at the end of the `deploy` job, `https://gu-....ecs.eu-west-3.on.aws`, or with
`terraform -chdir=infra/app output -raw url` (after the `init` shown in "Cleanup"). Open `/live` on it: the QR
code now works on phones. The URL stays the same for every deployment, but a destroyed and recreated service
gets a new one.

Measured: **7 minutes** from push to a working URL when nothing exists yet (about 1 minute of tests, build and
push, then 5 to 6 minutes for Express Mode to create the load balancer, certificate and task).

## How the pipeline works

`.github/workflows/deploy.yml` runs on every push and pull request.

**Job `test`** (every push, every pull request):
1. get the code, install Python 3.13;
2. install the dependencies and run `pytest`. One of the tests is the quality gate: it draws the samples the
   model claims to know and requires at least 70% right.

**Job `deploy`** (only on `main`, only if `test` passed, only if `DEPLOY_ENABLED` is `true`):
1. **Log in to AWS (OIDC, no stored keys):** GitHub gives the job a token saying "main of OWNER/guess-my-drawing";
   AWS checks it against the deploy role's trust policy and hands back credentials valid for one hour;
2. **Build the image** for linux/amd64, tagged with the short commit, with the commit inside (`GIT_SHA`);
3. **Push it to ECR;**
4. **Create or update the infrastructure:** `terraform apply -var image_tag=<commit>` in `infra/app`. Terraform
   compares the code with what exists: usually only the image changed, so it updates the service in place;
5. **Wait until every visitor gets it:** poll `/health` every 3 seconds until 10 answers in a row show the new
   commit. Fail after 20 minutes.

Only one deployment runs at a time (`concurrency: deploy`, and Terraform's lock file in S3); a push during a
deployment waits its turn. In a real team you would also run `terraform plan` on every pull request and review
it before merging, because a broken Terraform change goes straight to production here.

**What happens on AWS during an update (canary):** Express Mode starts the new version next to the old one and
sends it 5% of the traffic for 3 minutes. If more than 1% of requests fail, it rolls back on its own. Otherwise
it sends 100% to the new version, waits 3 more minutes, then stops the old one. So for a few minutes two
versions answer, and `/live` can jump between two scores.

## Ship v2

    echo '{ "model": "v2" }' > config.json
    git commit -am "Ship v2: 345 doodles" && git push

Watch the run in the **Actions** tab (or `gh run watch`). When it is green, refresh `/live`: same URL, model
`v2`, the new commit, and the cat is recognised. Measured from `git push` to everyone on v2: about
**6 minutes** (about 1 minute of tests, build and push, the first v2 answers at about 3 min 45 s, then the canary).

The votes are back to zero: they live in the memory of the task, and the deployment replaced the task.
A real application would keep them in a database.

## Watch v0 get refused

    echo '{ "model": "v0" }' > config.json
    git commit -am "Try v0" && git push

The `test` job goes red (`only 1/10 recognised`), `deploy` is skipped, and the live app keeps running the
previous version. Put things back with `git revert HEAD && git push`. Measured time to red: **22 to 23 seconds**.

## Common errors

| Error | Cause and fix |
|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | The token's `sub` does not match the deploy role's trust policy. Check `gh api repos/OWNER/REPO/actions/oidc/customization/sub`, fix `infra/bootstrap/terraform.tfvars` and apply bootstrap again. Also happens on another branch than `main`, which is intended |
| `Credentials could not be loaded` / `Could not load credentials from any providers` | The `AWS_DEPLOY_ROLE_ARN` secret is missing or empty, or the job has no `id-token: write` permission |
| The `deploy` job is skipped although the tests are green | `DEPLOY_ENABLED` is not `true`: `gh variable set DEPLOY_ENABLED --body true` |
| `AccessDeniedException ... is not authorized to perform: ecs:...` or `iam:PassRole` | The deploy role lacks that action. Add it to the `deploy` policy in `infra/bootstrap/main.tf`, scoped to this service if possible, and apply bootstrap again. The service must be called `guess-my-drawing` in the cluster `default` |
| `Resource Already Exists` with `not authorized to perform: ecs:DescribeServices` inside | Not a real conflict: Terraform could not check for a leftover service. Same fix as the row above |
| `missing required field ... AwsLogsConfiguration.LogStreamPrefix` | The AWS API requires `log_stream_prefix`, although the Terraform docs say it is optional |
| `Provider produced inconsistent result after apply` | A provider bug when a value is left for AWS to choose: write the value in the code. The resource was created anyway but marked *tainted*: run `terraform -chdir=infra/app untaint <resource>` before the next apply, or Terraform will delete and recreate it |
| `Error acquiring the state lock` | Another apply is running (wait), or one crashed. Only if you are sure nothing runs: `terraform force-unlock <id>` |
| `EntityAlreadyExists` or `RepositoryAlreadyExistsException` on the bootstrap apply | Leftovers with the same names from an earlier setup. Delete them, or import them into the state |
| `ValidationException: Unable to assume IAM role ... AWSServiceRoleForApplicationAutoScaling_ECSService` during the first creation | AWS is creating that role for the first time in your account. Express Mode retries by itself; it passed within a minute here |
| No default VPC | `aws ec2 create-default-vpc --region eu-west-3` |
| The task keeps restarting, logs say `exec format error` | The image was built for ARM (Apple Silicon). Build with `--platform linux/amd64` |
| The task keeps restarting, health checks fail | The container must listen on port 8000 and answer `/health`. Look at the logs in the log group `/ecs/guess-my-drawing` |
| The pipeline times out while `/health` alternates between two commits | The canary is still running, or ECS rolled back. Look at the service's **Deployments** tab in the ECS console and at the logs |
| The QR code points to `localhost` | Expected on your laptop: open the deployed URL instead |

## Cleanup and what it costs

Stop the pipeline first, so a push does not recreate what you delete:

    gh variable set DEPLOY_ENABLED --body false

**Delete the running app** (the part that costs money: service, load balancer, task, log group):

    terraform -chdir=infra/app init -backend-config="bucket=guess-my-drawing-tfstate-$(aws sts get-caller-identity --query Account --output text)"
    terraform -chdir=infra/app destroy -var image_tag=unused

To bring it back, set `DEPLOY_ENABLED` to `true` and click **Run workflow**: you get a new URL.

**Delete everything else** (state bucket, ECR repository and images, the three roles), only after the app:

    terraform -chdir=infra/bootstrap destroy

It never deletes the GitHub OIDC provider unless bootstrap created it. Then check that nothing is left in
eu-west-3 (Express Mode can take a few minutes to remove the load balancer after the last service):

    aws ecs list-services --cluster default --region eu-west-3
    aws elbv2 describe-load-balancers --region eu-west-3 --query "LoadBalancers[].LoadBalancerName"
    aws ecr describe-repositories --region eu-west-3 --query "repositories[].repositoryName"
    aws logs describe-log-groups --region eu-west-3 --query "logGroups[?contains(logGroupName, 'guess-my-drawing')].logGroupName"

While it runs, in eu-west-3 (AWS public prices, December 2026):

| What | Price | Per day |
|---|---|---|
| Fargate task, 1 vCPU + 2 GB | $0.0486 + 2 x $0.0053 per hour | $1.42 |
| Application Load Balancer | $0.02646 per hour, plus about $0.0084 per LCU-hour of traffic | about $0.85 |
| Public IPv4 addresses (load balancer and task) | $0.005 per address per hour | about $0.50 |
| ECR storage (a few images of 300 MB) | $0.10 per GB-month | under $0.01 |
| **Total** | | **about $2.80 a day**, under $0.15 an hour |

The bootstrap layer alone costs almost nothing (a few cents a month of S3 and ECR storage).
Delete everything when you are done: forgetting it costs about $85 a month.
