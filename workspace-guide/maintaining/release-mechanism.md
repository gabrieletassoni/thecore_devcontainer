# The release mechanism

Host apps on GitLab are released by promoting a tested release candidate. This page is for the Maintainer who looks after that mechanism: its token, its protections, moving an app to it, the production deploy and the checks that watch over it. To release a version, follow [Releasing a host app](../releasing/host-app-release.md) instead: you need nothing from here.

Most of the time there is nothing to do. Come here when:

- a job says that the [promotion token](#the-promotion-token) is missing or refused;
- the [nightly audit](#the-nightly-audit) is red;
- an app [moves to the release file](#move-a-host-app-to-the-release-file);
- an app gets a [production server](#enable-a-production-deploy);
- [`atom-ci-conformance`](#the-conformance-check) is red.

The parts, and where each one lives:

| Part | Where |
| --- | --- |
| the release jobs and the conformance check | [the CI line](https://github.com/gabrieletassoni/thecore/blob/atom-ci/v3/README.md#host-apps-release-candidates-gitlab-thecore69-thecore70-thecore71-thecore72), one file that every app includes: an app never has a copy |
| the promotion token | a CI/CD variable of the GitLab group that holds the host apps |
| the protections | the settings of each app's GitLab project |
| the nightly audit | a scheduled job in one project of your GitLab, which holds the list of the audited apps |
| why it works this way | [ADR 0021](https://github.com/gabrieletassoni/thecore/blob/master/docs/adr/0021-host-apps-are-released-by-promoting-a-tested-candidate.md) |

Which group, and which project runs the audit, is in the Forge section of your [WORKSPACE.md](../../../WORKSPACE.md). As everywhere in the guide, `release/N` is your release line, `release/3` for Thecore 3.

## The promotion token

**What it is.** A group access token of the group that holds the host apps, with the role **Maintainer** and the scope **`api`**. It is never a person's token, so no release depends on one person.

**What it does.** The job `atom-ci-promote` creates the stable tag `X.Y.Z` and its Release with it. The job `atom-ci-production-deploy` uses it to check that a promotion made them.

**What it could do.** Everything a Maintainer can do through GitLab's API, in every project of the group. Treat its value as a secret: it is never in git, in a ticket, in a log or in a chat ([Secrets](../rules/secrets.md)).

**Where it lives.** In the group, under **Settings > CI/CD > Variables**, as `ATOM_CI_PROMOTION_TOKEN`, **masked and protected**. Protected means that only the pipelines of protected branches and tags receive it, which is one reason why the [tags are protected](#the-protections).

### Renew it

*Who: an Owner of the group, or an automatic rotation if your GitLab has one. The Forge section of your [WORKSPACE.md](../../../WORKSPACE.md) says which.*

Every group access token expires, after a year at most unless your GitLab allows longer. Renew it **before** that, and always by **rotating** it: a rotated token keeps its user, and `atom-ci-production-deploy` recognises the versions that user promoted. A new token is another user.

If a rotation is automatic, there is nothing to do by hand unless it reports a failure. By hand:

1. Check that no `atom-ci-promote` or `atom-ci-production-deploy` is running: the old value stops working at once.
2. In the group, open **Settings > Access tokens**, and select **Rotate** on the token's line. Copy the new value: GitLab shows it only once.
3. In **Settings > CI/CD > Variables**, edit `ATOM_CI_PROMOTION_TOKEN` and replace only its value. It stays masked and protected.

### It is missing, refused or expired

Nothing is lost: a promotion checks everything before its first step, and starting it again finishes the work.

| What you see | What happened | Do this |
| --- | --- | --- |
| `ATOM_CI_PROMOTION_TOKEN is not set` | the candidate was created before its tags were protected, or the group has no such variable | check the [protections](#the-protections). If they were missing, add them and create the next candidate. If they were there, an Owner sets the variable, then start the job again |
| `GitLab refused the promotion token`, and the token is active in **Settings > Access tokens** | the variable holds an old value, or the token has a lower role or another scope | rotate it and save the new value, if role and scope are right. Otherwise create a new one, below |
| `GitLab refused the promotion token`, and the token is not active | it expired or was revoked | create a new one, below |
| `is a token of ..., not a group access token` | someone gave a token by hand when starting the job, or the variable holds a person's | start the job again without giving that variable. If the group's variable is wrong, correct it |

**Create a new one** only when the old one can't be rotated. An Owner of the group opens **Settings > Access tokens**, selects **Add new token**, and gives it the role Maintainer, the scope `api` and the longest expiry offered. Then they save its value as in step 3 above, or, if the variable does not exist, add it there, masked and protected. If an automatic rotation looks after it, give it the same name as before.

After that, the versions promoted with the old token stay good for customers, but `atom-ci-production-deploy` refuses them: to deploy to production, release a new version.

## The protections

GitLab gives the promotion token and the key of the servers only to protected tags, and lets only those who may create a tag start its manual jobs. So these settings decide who can release. Each host app has its own, and they must be:

| Setting | Value |
| --- | --- |
| Protected tag `*` | "Allowed to create": Maintainers |
| Protected tag `*-rc.*` | "Allowed to create": Maintainers |
| Any other protected tag rule | Maintainers or No one: when several rules fit a tag, GitLab applies the most permissive |
| Protected branch `release/N` | "Allowed to push and merge": No one. Changes arrive by merge request. The same holds for every rule that fits the branch, one with a `*` included |

*Who: a Maintainer of the project.* In the project, open **Settings > Repository**:

1. Expand **Protected tags** and select **Add new**. In **Tag** write `*`, select **Create wildcard**, choose **Maintainers** in "Allowed to create", and select **Protect**. Do the same for `*-rc.*`. To correct a rule that is already there, change its "Allowed to create".
2. Expand **Protected branches** and look for `release/N`. Set "Allowed to push and merge" to **No one**, and leave "Allowed to merge" to those who merge requests.

An app made by `thecore-workspace add-app --new` already has its branch right and the tag rule `*.*.*`, which does no harm: add the two above.

Protecting the tags does not repair a candidate created before: its pipeline never receives the protected variables. Create the next one.

## The nightly audit

Settings can be changed by mistake, and nothing else would tell. Every night a scheduled job runs the CI line's `protection-audit` on the apps of its list. It only reads. It reports an app whose protections are not those above, and a stable tag that no promotion made.

Green means that every app of the list was read and is right. **An app that is not in the list is not audited:** the log ends with `Projects:` and their number.

Red means that something must be corrected, or that something could not be read. Open the log of the job: each finding names the project, then what is wrong, and on the next line the remedy.

```
group/my-app: the tags `*-rc.*` are not protected.
  In Settings > Repository > Protected tags, protect `*-rc.*` with "Allowed to create": Maintainers only.
group/other-app: nothing to report

Projects: 2, to look at: group/my-app
```

| The log says | Do this |
| --- | --- |
| `are not protected`, `can be created by ..., not by Maintainers only`, `is not protected`, `accepts direct pushes from` | put the setting back as in [The protections](#the-protections), and find out who changed it and why |
| `the stable tag ... has no Release` | if a promotion was interrupted, start `atom-ci-promote` again in the accepted candidate's pipeline: it finishes it. If someone made the tag by hand, delete it in **Code > Tags** |
| `the Release of the stable tag ... was made by` a person | no promotion made this version. Do what the log says, and check that no customer received it |
| `does not record its promotion: someone edited it` | **don't delete the tag**, the release may be genuine. Put the two lines back in the Release, with the values in the log of its `atom-ci-promote` |
| `no release candidate yet, so its stable tags are not checked` | nothing: it is a note, not a finding. Stable versions older than the app's first candidate are never reported |
| `not audited, or only in part`, with `GitLab refused the token, or a project's path is wrong` | check the path in the list, then the audit's own token, below |
| `not audited, or only in part`, with another error | GitLab did not answer: start the job again |
| `Nothing was audited: ATOM_CI_AUDIT_TOKEN is not set` | the variable is missing in the project that runs the audit, or the job runs on a branch that is not protected |

When you have corrected it, retry the job: it must be green.

**To add an app,** put its path in the job's list, in the project that runs the audit, with a merge request. Do it when the app [moves to the release file](#move-a-host-app-to-the-release-file).

**Its token** is not the promotion's. `ATOM_CI_AUDIT_TOKEN` is a group access token with the role Maintainer, which GitLab requires to show these settings, and the scope `read_api` only, so it can change nothing. It lives in a masked and protected variable of the project that runs the audit. Renew it like the other. It can also be replaced with a new one: no release depends on its user.

If your GitLab has no such job yet, [the CI line's README](https://github.com/gabrieletassoni/thecore/blob/atom-ci/v3/README.md#protection-audit) has one to copy. Put it in a project whose schedule does not belong to a person and whose red pipelines reach the Maintainers by mail.

## Move a host app to the release file

*Who: a developer for the merge request, a Maintainer for the settings and the first candidate.* An app that [still uses the previous mechanism](../releasing/host-app-release.md#before-you-start-does-this-app-release-this-way), or that only runs checks, moves with one merge request. The versions already published stay stable, and nothing is done to them.

### 1. Prepare the project

1. Set [the protections](#the-protections). This comes first: a candidate created earlier can't be deployed or promoted.
2. Check that the group has `ATOM_CI_PROMOTION_TOKEN`.
3. Decide who the app's testers are, and write it in your tracker.

### 2. Change the CI file

On a ticket's branch, in the app's `.gitlab-ci.yml`:

1. **Include the line's four files,** `versions.yml`, `host-security.yml`, `host-test.yml` and `host-release.yml`, all from the same branch of the line, and set the app's name, licence and supplier. Copy the block from [the CI line's README](https://github.com/gabrieletassoni/thecore/blob/atom-ci/v3/README.md#host-apps-release-candidates-gitlab-thecore69-thecore70-thecore71-thecore72) and put your values in its `variables:`.
2. **Delete the app's own jobs** that test, write the SBOM, check the licences, build the image, create the Release or deploy. The line has them all.
3. **Delete `workflow:`.** The line's own decides which tags get a pipeline, and the app's would replace it: a candidate would run nothing.
4. **Keep what is really the app's.** What the image needs before the build, such as a client library, goes in `.atom-ci-rc-build-prepare`, with its own `script:`. If the file has `stages:`, it lists `test`, `build` and `deploy` in this order.
5. **Make the app's own checks run on a candidate too,** rubocop for example:

   ```yaml
   rubocop:
     needs:
       - job: atom-ci-release-tag
         optional: true
     rules:
       - !reference [.atom-ci-release-candidate, rules]
       - if: $CI_COMMIT_BRANCH
   ```

   A job with neither `rules:` nor `only:` runs on every tag's pipeline: give it one.
6. **Commit the coverage floor.** If the app has no `.coverage-floor.yml`, the first run of `atom-ci-host-test` is red and prints the values to put in it.
7. **Update the app's documentation** where it describes the old jobs.

The details are in [the CI line's README](https://github.com/gabrieletassoni/thecore/blob/atom-ci/v3/README.md#what-the-host-app-provides).

Leave the `version` file alone in this merge request. Merge it when it is green.

### 3. Add it to the nightly audit

Put the app's path in [the audit's list](#the-nightly-audit).

### 4. Make the first release

Follow [Releasing a host app](../releasing/host-app-release.md) from step 1, with the next version the app really needs.

### How to tell that it succeeded

The app has moved when all of these are true:

| When | Where to look | What you should see |
| --- | --- | --- |
| on the merge request | the log of `atom-ci-conformance` | `This host app releases only through the line.` |
| after the merge of the new version | **Build > Pipelines** and **Code > Tags** | the pipeline of `release/N` ran only checks: no image, no deploy, no new tag |
| after the first candidate | its pipeline | green, and the log of `atom-ci-rc-deploy` names every test installation, or says `No deploy was made` if the app has no test server |
| after the first candidate | **Deploy > Releases** | no release candidate in the list |
| after the first promotion | the Release `X.Y.Z`, and **Deploy > Container registry** | the "Image digest" of the Release is the digest of both `backend:X.Y.Z-rc.N` and `backend:X.Y.Z` |
| the night after | the log of the audit | `nothing to report` for the app |

Until the first promotion the move is not finished: keep its ticket open.

## Enable a production deploy

For an app installed on a server that GitLab can reach, such as a cloud installation. Customers with an installer don't need it. **It runs only from the stable tag that a promotion made:** there is no way to deploy a release candidate, a branch or a tag made by hand to production.

1. **Prepare the server:** Docker with Compose, and the public half of the key `SSH_PRIVATE_KEY` of the CI variables among those that may log in. That variable is protected, so [the tags must be](#the-protections).
2. **Add the target** to the app's repo, on a ticket's branch: a folder of its own, one for each installation, with exactly these two files:

   ```
   vendor/deploytargets/<provider>/docker_host             ssh://<user>@<server>:<port>
   vendor/deploytargets/<provider>/<installation>.env      the installation's settings
   ```

   Always write the port, 22 included. Start the `.env` from that of a test installation, and change at least `COMPOSE_PROJECT_NAME` and the domains. No password or key goes in it ([Secrets](../rules/secrets.md)): [the deploy's documentation](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/docs/agents/production-and-deploy.md) lists the variables and says how the server keeps its secrets. Don't add a file named `image`: only the image `backend` is promoted.
3. **Merge it, and [release the next version](../releasing/host-app-release.md).** The deploy reads the target from the commit of the tag, so the versions released before can't use it.
4. **Start it.** After the promotion, the stable tag `X.Y.Z` has a pipeline with one job, `atom-ci-production-deploy`, and waits. A Maintainer opens it and starts the job when production may be updated. The pipeline stays "blocked" until then: that is normal.

**What you should see:** the log says that `X.Y.Z comes from a promotion`, then names every production installation, and the job is green. It installs the image already published, without building it again.

Each refusal says what to do, and [the CI line's README](https://github.com/gabrieletassoni/thecore/blob/atom-ci/v3/README.md#production-deploy) lists them all. The job does not compare versions: whoever starts it in an older tag's pipeline installs that older version.

**To turn it off,** rename `docker_host` to `docker_host.disabled` and merge. It holds from the next version: the tags already made keep their job.

## The conformance check

`atom-ci-conformance` runs in every pipeline of every host app, and checks that the app releases only through the line. The app does nothing to have it.

| The log says | Result |
| --- | --- |
| `This host app releases only through the line.` | green |
| `This host app includes ci/gitlab/host-release.yml, and still releases on its own:` | **red** |
| `This host app does not include ci/gitlab/host-release.yml` | green for now, a report only: it lists what to remove when the app moves. It becomes red for every app when the last one has moved |

Below the red line the log names each job, what gave it away and the remedy:

| The job | Do this |
| --- | --- |
| `builds or pushes an image` | delete it: `atom-ci-rc-build` builds the image. What the image needs first goes in `.atom-ci-rc-build-prepare`. Any image counts, also one that is not the app's |
| `stores the evidence of a release` | delete it: `atom-ci-rc-evidence` and `atom-ci-promote` do it |
| `creates a Release or a version tag` | delete it: `atom-ci-promote` does it |
| `deploys` | delete it: `atom-ci-rc-deploy` installs a candidate, `atom-ci-production-deploy` a stable version |
| `changes how the line's own job works` | delete the keys it names. A line's job may get only `tags`, `variables` and an `after_script` |

Two more messages:

- `nothing was checked`: the CI file, or one it includes, can't be read. Correct the file the log names.
- `Included from elsewhere, not checked`: the app includes a file of another project or server. It is not a fault, but nobody checks it: look there yourself.

The check reads the CI file and the scripts its jobs run, and nothing else. It catches a mistake, not someone who hides a release on purpose. Never silence it: a change to the check goes to [the CI line](https://github.com/gabrieletassoni/thecore/issues).

## What it does not protect from

These limits are known and accepted:

- **An administrator of the GitLab instance bypasses the protections:** they can create any tag and change any setting. The nightly audit then reports the setting, and the stable tag if no promotion made it. It reports it afterwards, it does not prevent it.
- **A CI change merged into `release/N` can use the promotion token,** because the jobs of a protected branch receive it. Look at every merge request that touches `.gitlab-ci.yml`, or a script its jobs run, with this in mind.
- **A Maintainer can create a stable tag by hand.** It publishes no image, the production deploy refuses it, and the audit reports it.
- **Whoever can change the CI line changes the release jobs of every app,** because the apps include its branch.

Back to [Maintaining](README.md).
