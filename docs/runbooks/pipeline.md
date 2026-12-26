# The image pipeline

GitHub builds the laptop's OS image, boots it in a virtual machine, signs it and publishes it. It does this after every push to `main`, and once a day to take Fedora's updates. The laptop installs whatever the tag `stable` names, and `stable` moves only when a run has passed every step. [The plan](../plan.md) says what each step checks. This page covers what the pipeline can ask of you.

## When it emails you

A run that fails, or runs out of time, opens an issue in this repo titled "The image pipeline needs attention", or adds a comment to the one that is open. The issue mentions you, so GitHub emails you.

Nothing is wrong on the laptop when this happens. `stable` has not moved, so the laptop keeps the last good image. The comment links to the run. Start a Claude Code session in this repo and ask it to fix the pipeline: it reads the run's log from that link. The next run that moves `stable` closes the issue.

## If a run cannot read the image without signing in

**What it is about.** The laptop signs in to nothing, so it can only fetch an image that anyone can fetch. The image's package on GitHub therefore has to be public. It holds nothing secret, because it is built from this public repo.

On 2026-12-26 the package was already readable without signing in when the first run got that far, so there was nothing to do. This section is for the day a run stops at the step "Check that the image refuses both", saying the image could not be read without signing in. The email above arrives. If the package turns out to be private, make it public:

1. Signed in to GitHub, open your profile's **Packages** tab, <https://github.com/amamparo?tab=packages>, and click the package named `os`. On the right-hand side of its page, click **Package settings**.
2. At the bottom of that page, under "Danger Zone", click **Change visibility**.
3. Select **Public**. To confirm, type `os`, then click **I understand the consequences, change package visibility**. The package's page now says "Public" next to its name.
4. Open the failed run from the email. In its upper-right corner, open **Re-run jobs** and click **Re-run all jobs**. This run should pass and move `stable`, which closes the issue.

**It cannot be undone.** GitHub does not let a public package become private again. [decisions.md](../decisions.md) records the choice.
