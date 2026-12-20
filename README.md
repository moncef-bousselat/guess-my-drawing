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

## How it fits together

```mermaid
flowchart LR
    dev[You: git push] --> gh
    subgraph gh[GitHub Actions]
        test[test: pytest + quality gate] -->|only if green| deploy[deploy: build, push, update]
    end
    deploy -->|image tagged with the commit| ecr[(Amazon ECR)]
    deploy -->|update-express-gateway-service| ecs
    subgraph aws[AWS, eu-west-3]
        ecr --> ecs[ECS Express Mode: HTTPS load balancer + 1 Fargate task]
    end
    phones[Phones in the room] -->|https://...ecs.eu-west-3.on.aws| ecs
```

GitHub proves who it is to AWS with a short-lived token (OIDC), so no AWS key is stored anywhere.

| File | Role |
|---|---|
| `app.py` | API and pages: `/` to draw, `/live` for the QR code and the live accuracy, `/health` for the version and commit |
| `model.py` | Loads a model version and makes a guess |
| `preprocess.py` | Turns pen strokes into the 28x28 image the model expects |
| `config.json` | Which model version goes into the image |
| `models/` | `v0` and `v1` (ONNX files), and the labels and image settings of each version. `v2.onnx` is downloaded, see below |
| `static/` | The two web pages |
| `tests/` | The tests, including the **quality gate**: a model that fails on its own labels is refused |
| `Dockerfile` | The image: Python, the dependencies, the model, and the commit it was built from |
| `.github/workflows/deploy.yml` | The pipeline: `test` on every push, `deploy` on `main` if the tests pass |
| `deploy/setup.sh` | One-time AWS setup: ECR repository, roles, GitHub OIDC provider, deploy role |
| `deploy/create.sh` | The first deployment, by hand |
| `deploy/destroy.sh` | Deletes everything that costs money |
| `tools/make_v0.py` | Makes v0 (needs `pip install onnx`) |
| `tools/get_v2.py` | Downloads v2 and picks the image settings that work best on seven sample doodles |
| `tools/export_v1.py` | Converts the original PyTorch weights of v1 to ONNX (needs `torch` and `onnx`) |
| `RUNBOOK.md` | The live demo, minute by minute |

**Why v2 is not in git:** the Hugging Face repository has no licence that clearly allows republishing the
file. So the Dockerfile and the pipeline download it from a pinned revision and check its sha256.

## Prerequisites

- Docker (with `buildx`, included in Docker Desktop and recent Docker Engine)
- Python 3.13 (3.12 works too) to run the tests
- For the deployment: an AWS account, [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
  recent enough to know `aws ecs create-express-gateway-service` (2.44 works; check with `aws ecs help | grep express`),
  the [GitHub CLI](https://cli.github.com/) (`gh auth login`), `jq` and `curl`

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
    curl -fsSL -o models/v2.onnx https://huggingface.co/Xenova/quickdraw-mobilevit-small/resolve/ceb1c5cc6d623c6cffac36dca08c1903ba879755/onnx/model.onnx
    pytest -v

Try the quality gate: set `config.json` to `v0` and run `pytest` again. One test fails with
`only 1/10 recognised`. With `v1` (10/10) and `v2` (7/7 doodles) everything passes.

## One-time setup: AWS and GitHub

Everything runs in **eu-west-3 (Paris)**. You need a **default VPC** there (every account has one unless it
was deleted; if `aws ec2 describe-vpcs --filters Name=isDefault,Values=true --region eu-west-3` shows nothing,
run `aws ec2 create-default-vpc --region eu-west-3`).

1. **Check which AWS account you are using.** Everything below creates resources in it.

       aws sts get-caller-identity

2. **Create the GitHub repository and push the code**, with deployment still off (the `deploy` job only
   runs once the repository variable `DEPLOY_ENABLED` is `true`, so this first push only runs the tests):

       gh repo create guess-my-drawing --public --source . --push

3. **Create the AWS side:**

       deploy/setup.sh OWNER/guess-my-drawing

   It creates, or reuses if they already exist:
   - the ECR repository `guess-my-drawing`, where images are stored;
   - `ecsTaskExecutionRole` (trusted by `ecs-tasks.amazonaws.com`, policy `AmazonECSTaskExecutionRolePolicy`):
     ECS uses it to pull the image and write the logs;
   - `ecsInfrastructureRoleForExpressServices` (trusted by `ecs.amazonaws.com`, policy
     `AmazonECSInfrastructureRoleforExpressGatewayServices`): Express Mode uses it to create the load balancer,
     security groups, certificate and scaling for you;
   - the GitHub OIDC provider, so AWS accepts GitHub's tokens;
   - `guess-my-drawing-deploy`, the role GitHub Actions uses. It trusts **only the `main` branch of this
     repository**, and may only push to this one ECR repository, update and describe this one service, and
     pass the two ECS roles to ECS.

   About the trust: GitHub's token contains a `sub` claim that says which repository and branch is asking.
   Repositories created after 15 July 2026 use numeric IDs in it, for example
   `repo:OWNER@12345/guess-my-drawing@67890:ref:refs/heads/main`. `setup.sh` asks GitHub for the exact
   prefix with `gh api repos/OWNER/guess-my-drawing/actions/oidc/customization/sub`.

4. **Give GitHub the deploy role** (a secret, so its ARN never appears in the logs):

       gh secret set AWS_DEPLOY_ROLE_ARN --body "$(aws iam get-role --role-name guess-my-drawing-deploy --query Role.Arn --output text)"

New IAM roles can take about a minute to work. If the next step fails with an error about assuming a role,
wait a minute and run it again.

## First deployment, by hand

Do it once by hand to see every piece, and to see why nobody wants to do it for every change.

    export AWS_REGION=eu-west-3
    REGISTRY=$(aws sts get-caller-identity --query Account --output text).dkr.ecr.eu-west-3.amazonaws.com
    TAG=$(git rev-parse --short HEAD)

    # 1. build the image for the processors AWS runs (also needed on an Apple Silicon Mac)
    docker build --platform linux/amd64 --build-arg GIT_SHA=$TAG -t $REGISTRY/guess-my-drawing:$TAG .

    # 2. log in to ECR and push the image
    aws ecr get-login-password | docker login --username AWS --password-stdin $REGISTRY
    docker push $REGISTRY/guess-my-drawing:$TAG

    # 3. create the service and wait for its URL
    deploy/create.sh $TAG

`create.sh` creates an **ECS Express Mode** service: port 8000, health check `/health`, 1 vCPU, 2 GB,
exactly 1 task (the votes live in the memory of that one task). Express Mode creates the HTTPS load balancer,
certificate and security groups for you. It prints the public URL, `https://....ecs.eu-west-3.on.aws`.
Open `/live` on it: the QR code now works on phones.

Measured: about **TBD** minutes for the first creation.

Then turn the pipeline on:

    gh variable set DEPLOY_ENABLED --body true

## How the pipeline works

`.github/workflows/deploy.yml` runs on every push and pull request.

**Job `test`** (every push, every pull request):
1. get the code, install Python 3.13;
2. download v2 and check its sha256;
3. install the dependencies and run `pytest`. One of the tests is the quality gate: it draws the samples the
   model claims to know and requires at least 70% right.

**Job `deploy`** (only on `main`, only if `test` passed, only if `DEPLOY_ENABLED` is `true`):
1. **Log in to AWS (OIDC, no stored keys):** GitHub gives the job a token saying "main of OWNER/guess-my-drawing";
   AWS checks it against the deploy role's trust policy and hands back credentials valid for one hour;
2. **Build the image** for linux/amd64, tagged with the short commit, with the commit inside (`GIT_SHA`);
3. **Push it to ECR;**
4. **Tell ECS to run it:** `aws ecs update-express-gateway-service` with the full container definition, image
   *and* port 8000 (send both, so the port is not lost);
5. **Wait until every visitor gets it:** poll `/health` every 3 seconds until 10 answers in a row show the new
   commit. Fail after 20 minutes.

Only one deployment runs at a time (`concurrency: deploy`); a push during a deployment waits its turn.

**What happens on AWS during an update (canary):** Express Mode starts the new version next to the old one and
sends it 5% of the traffic for 3 minutes. If more than 1% of requests fail, it rolls back on its own. Otherwise
it sends 100% to the new version, waits 3 more minutes, then stops the old one. So for a few minutes two
versions answer, and `/live` can jump between two scores.

## Ship v2

    echo '{ "model": "v2" }' > config.json
    git commit -am "Ship v2: 345 doodles" && git push

Watch the run in the **Actions** tab (or `gh run watch`). When it is green, refresh `/live`: same URL, model
`v2`, the new commit, and the cat is recognised. Measured from `git push` to everyone on v2: **TBD**.

The votes are back to zero: they live in the memory of the task, and the deployment replaced the task.
A real application would keep them in a database.

## Watch v0 get refused

    echo '{ "model": "v0" }' > config.json
    git commit -am "Try v0" && git push

The `test` job goes red (`only 1/10 recognised`), `deploy` is skipped, and the live app keeps running the
previous version. Put things back with `git revert HEAD && git push`. Measured time to red: **TBD**.

## Common errors

| Error | Cause and fix |
|---|---|
| `Not authorized to perform sts:AssumeRoleWithWebIdentity` | The token's `sub` does not match the deploy role's trust policy. Check `gh api repos/OWNER/REPO/actions/oidc/customization/sub` and run `deploy/setup.sh OWNER/REPO` again (it updates the trust policy). Also happens on another branch than `main`, which is intended |
| `Credentials could not be loaded` / `Could not load credentials from any providers` | The `AWS_DEPLOY_ROLE_ARN` secret is missing or empty, or the job has no `id-token: write` permission |
| The `deploy` job is skipped although the tests are green | `DEPLOY_ENABLED` is not `true`: `gh variable set DEPLOY_ENABLED --body true` |
| `AccessDenied ... ecs:UpdateExpressGatewayService` or `iam:PassRole` | The deploy role's policy does not cover the service or role named in the error. The service must be called `guess-my-drawing` in the cluster `default` |
| `aws: error: argument operation: Invalid choice` on an `express-gateway-service` command | Your AWS CLI is too old: update it |
| `create.sh` fails with `Unable to assume the service linked role` | The new roles are not visible yet. Wait a minute and run it again |
| No default VPC | `aws ec2 create-default-vpc --region eu-west-3` |
| The task keeps restarting, logs say `exec format error` | The image was built for ARM (Apple Silicon). Build with `--platform linux/amd64` |
| The task keeps restarting, health checks fail | The service lost port 8000, or the health check path is not `/health`. The update must send `containerPort=8000` with the image |
| `sha256sum: WARNING: 1 computed checksum did NOT match` | The v2 download is broken or changed. The URL is pinned to a revision, so try again; never just remove the check |
| The pipeline times out while `/health` alternates between two commits | The canary is still running, or ECS rolled back. Look at the service's **Deployments** tab in the ECS console and at the task logs in CloudWatch |
| The QR code points to `localhost` | Expected on your laptop: open the deployed URL instead |

## Cleanup and what it costs

    deploy/destroy.sh

It deletes the service(s), the ECR repository and its images, the log groups (they survive the service) and
the GitHub deploy role, then lists anything left in eu-west-3 that costs money. It keeps the two ECS roles
and the GitHub OIDC provider: they are free and other projects may use them. The load balancer can take a few
minutes to disappear after the last service.

While it runs, in eu-west-3 (AWS public prices, December 2026):

| What | Price | Per day |
|---|---|---|
| Fargate task, 1 vCPU + 2 GB | $0.0486 + 2 x $0.0053 per hour | $1.42 |
| Application Load Balancer | $0.02646 per hour, plus about $0.0084 per LCU-hour of traffic | about $0.85 |
| Public IPv4 addresses (load balancer and task) | $0.005 per address per hour | about $0.50 |
| ECR storage (a few images of 300 MB) | $0.10 per GB-month | under $0.01 |
| **Total** | | **about $2.80 a day**, under $0.15 an hour |

A second copy of the service (the demo fallback) shares the load balancer and adds about $1.55 a day.
Delete everything when you are done: forgetting it costs about $85 a month.
