# Runbook: live demo, Wednesday 23 December 2026

For the talk "a model nobody can use is worth little: DevOps is how you ship it, again and again, without fear".
All times below were measured on 20 December 2026, during the rehearsal.

## Measured times

| What | Time |
|---|---|
| Pipeline red on v0 (tests fail, nothing deployed) | **22 s** |
| From nothing to a working URL (Run workflow after a destroy) | **7 min 10 s**: tests 14 s, build and push 27 s, `terraform apply` 18 s, load balancer + certificate + task 5 min 37 s |
| `git push` of v2 → first v2 answer (5% canary starts) | about 3 min 45 s |
| `git push` of v2 → **everyone on v2** | **about 6 min** (5 min 55 s and 5 min 57 s in two runs) |
| `git push` of v2 → pipeline green | about 6 min 30 s |
| Destroy of the app layer | a few minutes (the load balancer goes a little later) |

## The story, in order

1. **Laptop:** v1 runs on localhost. The QR code fails on phones: `localhost` is the phone itself.
2. **Live:** the same v1, deployed by the pipeline before the talk. The QR code works, the room votes.
   Show `infra/app/main.tf` and `deploy.yml`: the infrastructure is described, not typed.
3. **Ship v2:** `git push`, nothing typed on AWS. About 6 minutes (talk through the canary). Same link, the cat is
   recognised.
4. **Votes are back to zero:** they live in memory, a real app needs a database. The room votes on v2.
5. **Try v0:** `git push`, red in 22 seconds, nothing deployed. v2 is still there, and so are the votes
   (proof that nothing was deployed: every deployment resets them).

## Tuesday 22 December, evening

1. **Check the accounts:** `aws sts get-caller-identity` (the personal account) and `gh auth status`.
2. **Reset `main` to v1.** `main` ends on the v0 commit after every rehearsal.

   If the service still runs (a normal deployment, about 6 minutes):

       echo '{ "model": "v1" }' > config.json && git commit -qam "Reset the demo to v1" && git push

   If it was destroyed (from nothing, about 7 minutes):

       echo '{ "model": "v1" }' > config.json && git commit -qam "Reset the demo to v1"
       gh variable set DEPLOY_ENABLED --body true
       git push

   **Do not open the URL before the pipeline is green.** A device that asks too early remembers "this name
   does not exist" for up to 15 minutes (DNS negative cache).
3. **Check the live app:** `/health` shows v1 and the new commit, `/live` shows the QR code. Vote once from your
   phone and check that the vote shows on `/live`.
4. **Make the slide's QR code** from the final URL (it stays the same for every deployment, but changes if the
   service is destroyed and recreated, so do not destroy it after this):

       .venv/bin/python -c "import segno; segno.make('https://gu-....ecs.eu-west-3.on.aws/').save('qr.png', scale=10, border=2)"

5. **Rebuild the local v1 image** (the old one predates the commit on `/live`):

       docker build -t guess-my-drawing:v1 .

6. **Record the fallback video** (see "If something goes wrong"): a full v2 push from `git push` to green with
   `/live` visible, and a v0 push going red. Keep it on the laptop, not online.
7. **Reset `main` to v1 again** if the recording deployed v2.

Leaving it up overnight costs about $1.50.

## Wednesday, 30 minutes before

Open, in this order, with a big font:

1. Terminal in the repository: `git status` clean, `cat config.json` says v1, `git pull` done.
2. A second terminal running `docker run --rm -p 8000:8000 guess-my-drawing:v1`.
3. Browser tab: http://localhost:8000/live
4. Browser tab: `https://gu-....ecs.eu-west-3.on.aws/live` (check: model v1, the commit, 0 votes)
5. Browser tab: the repository's **Actions** tab, last run green.
6. Editor: `.github/workflows/deploy.yml` and `infra/app/main.tf`.
7. The fallback video, ready to play.
8. Phone: hotspot ready, in case the venue Wi-Fi blocks something.

Checks: `curl -s https://gu-....ecs.eu-west-3.on.aws/health` shows v1. `gh variable list` shows
`DEPLOY_ENABLED true`. If you will show the plan in step 2, run it once now: it needs
`terraform -chdir=infra/app init -backend-config="bucket=guess-my-drawing-tfstate-<account id>"` done on this laptop.

## On stage: the exact commands

**Step 1** (tab localhost/live): nothing to type, the container already runs. Phones scan the QR code and fail.

**Step 2** (tab live URL): phones scan, draw, vote. Optional, to show IaC:

    terraform -chdir=infra/app plan -lock=false -var image_tag=$(git rev-parse --short HEAD) | grep -E "No changes|Plan:"

It says "No changes": what runs matches the code. (The `grep` hides the "Refreshing state" lines, which show
your account ID in the ARNs.)

**Step 3**, ship v2:

    echo '{ "model": "v2" }' > config.json
    git commit -qam "Ship v2: 345 doodles"
    git push

Then the Actions tab. What happens and when (from the push):
- about 20 s: tests green;
- about 1 min: image built and pushed, `terraform apply` shows `1 to change` (only the image);
- about 3 min 45 s: the first v2 answers, for 5% of requests. `/live` can jump between two models;
- about 6 min: everyone on v2;
- about 6 min 30 s: pipeline green. Refresh `/live`: model v2, new commit, 0 votes.

**Step 4**: the room draws a cat and votes on v2.

**Step 5**, try v0:

    echo '{ "model": "v0" }' > config.json
    git commit -qam "Try v0, the untrained model"
    git push

Red in about 22 s (`only 1/10 recognised`), `deploy` skipped. `/live` still shows v2 and the same votes.

## If something goes wrong

| Step | Problem | Fallback |
|---|---|---|
| 1 | Docker does not start | Skip it: say what happens, the point is only "localhost is not reachable" |
| 2 | Live URL down | Check the Actions tab and `/health`. If it cannot come back in 2 minutes, play the video |
| 3 | Pipeline red or stuck | Play the video of the v2 push. Look at the failed step later: the README lists the errors met so far |
| 3 | Canary slower than expected | Keep talking about what the canary does; the pipeline fails on its own after 20 minutes |
| 4 | Nobody votes, Wi-Fi blocked | Phones on mobile data, or vote yourself from your phone |
| 5 | v0 goes green (should not happen) | Stop: the quality gate is broken. Revert with `git revert --no-edit HEAD && git push` |

There is no second copy of the service any more: Terraform manages one service. The video is the fallback.

## After the talk

    git revert --no-edit HEAD && git push        # back to v2 (deploys a new commit, about 6 minutes)

Then delete everything (see the README, "Cleanup and what it costs"):

    gh variable set DEPLOY_ENABLED --body false
    terraform -chdir=infra/app destroy -var image_tag=unused
    terraform -chdir=infra/bootstrap destroy

and finally the GitHub repository itself, since the v2 model file has no licence that allows republishing it.
