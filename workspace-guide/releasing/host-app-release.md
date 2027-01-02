# Releasing a host app

This page takes you through a whole release of a host app on GitLab, from the version number to the version customers can install. Follow it from top to bottom: you need to know nothing about releases before you start.

In one sentence: you publish a **release candidate**, the testers try it, and a Maintainer **promotes** that same image to the **stable release**.

```
 WHO            WHAT                                    WHAT GITLAB DOES

 Developer      1. merges the version X.Y.Z ----------> runs the checks, publishes nothing
                   into release/N                                 |
                                                                  v green
 Maintainer     2. creates the tag X.Y.Z-rc.1 --------> checks the tag, runs every check,
                                                        builds the image, stores the evidence,
                                                        installs it on the test server
                                                                  |
 Developer      3. writes the release ticket <--------------------+ green
                                |
                                v
 Testers        4. try X.Y.Z-rc.1
                     |                   |
                     | a problem         | all good: they write their OK on the ticket
                     v                   |
 Developer         fix, merge,           |
 Maintainer        tag X.Y.Z-rc.2,       |
                   back to step 3        v
 Maintainer     5. starts atom-ci-promote ------------> gives the tested image the version X.Y.Z,
                   with the ticket                      copies the evidence, creates the
                                                        stable tag and its Release
                                                                  |
 Developer      6. updates the customers' installers <------------+ green
```

The words used here, where "candidate" alone always means a release candidate:

- **Release candidate (rc):** a version offered to the testers, with the tag `X.Y.Z-rc.N`. It reaches the test server only, never a customer.
- **Stable release:** the version `X.Y.Z` that customers may receive. It is always a release candidate that the testers accepted.
- **Promotion:** what turns the accepted release candidate into the stable release, with the very image the testers tried.
- **Testers' OK:** the testers' written acceptance, on the release's ticket, of one exact release candidate.
- **Release evidence:** the test, security and SBOM reports of the release candidate, kept forever with the stable release.

In the commands and names below, replace `release/N` with your release line (`release/3` for Thecore 3), `X.Y.Z` with the version, and the number after `rc.` with the candidate's own: 1, 2, 3 and so on.

"Maintainer" is a role in GitLab: **Manage > Members** in the project shows who has it. Any Maintainer can do the Maintainer's steps. The rules behind this page are [Release channels](../rules/release-channels.md) and [Branching and tags](../rules/branching-and-tags.md).

## Before you start: does this app release this way?

Host apps are moving to this mechanism one at a time. Look at the app's CI file:

```bash
cd apps/<app>
git fetch origin
git show origin/release/N:.gitlab-ci.yml | grep host-release.yml
```

| What you find | What it means | What to do |
| --- | --- | --- |
| a line that includes `ci/gitlab/host-release.yml` | the app uses release candidates and promotion | follow this page |
| no such line, and the file has jobs of its own that build the image and deploy it | the app still uses the previous mechanism: **merging a new version into `release/N` is the release**. It builds the image, installs it on the test server and creates the stable tag at once | [Release an app on the previous mechanism](#release-an-app-on-the-previous-mechanism) |
| no such line, and no job that builds or deploys | the app only runs checks, like one just created | it can't be released yet: a Maintainer first [adds the release file](../maintaining/release-mechanism.md#move-a-host-app-to-the-release-file) to its CI |
| the app is on GitHub: there is no `.gitlab-ci.yml` | **releases of host apps on GitHub are not available yet.** The checks run, and a tag publishes nothing | wait, or host the app on GitLab |

If you are not sure between the second and the third, open the log of the job `atom-ci-conformance` in the last pipeline of `release/N`: it lists the jobs with which the app releases on its own.

### Before the first candidate of an app

*Who: a Maintainer, once per app.* In GitLab, open **Settings > Repository** and check these two, and add or correct what is missing:

- **Protected tags:** `*` and `*-rc.*` are both there, and "Allowed to create" is **Maintainers**. An app made by `thecore-workspace add-app --new` has the rule `*.*.*` instead: add these two;
- **Protected branches:** for `release/N`, "Allowed to push and merge" is **No one**.

Do it **before you create the tag**. GitLab gives the key of the test server and the promotion's token only to protected tags, and it decides so when the pipeline starts: for a candidate created earlier, protecting the tags and retrying is not enough, and you need the [next one](#4-the-testers-try-it).

## 1. Prepare the version

*Who: a developer.*

1. Check that every ticket of this release is merged into `release/N`, and that the ATOM versions it needs are published and in the app's `Gemfile.lock` ([Releasing a gem](gem-release.md)).
2. Check that no ATOM is linked: `thecore-workspace status`.
3. Find the next version as in [Commits and version bumps](commits-and-versions.md#from-commits-to-the-next-version).
4. Write it in the `version` file, as plain `X.Y.Z`, without `-rc`:

```bash
cd apps/<app>
git fetch origin
git switch --no-track -c feature/release-X.Y.Z origin/release/N
echo "X.Y.Z" > version
git commit -am "chore(release): X.Y.Z"
git push -u origin feature/release-X.Y.Z
glab mr create --target-branch release/N
```

5. Merge the merge request when it is green.

**What you should see:** in GitLab, **Build > Pipelines** shows a new pipeline for `release/N`. It runs the checks and nothing else: no image, no deploy, no tag. Wait until it is green.

## 2. Create the release candidate

*Who: a Maintainer. If you are not one, ask any of them.*

In GitLab:

1. Open the project, then **Code > Tags**, and select **New tag**.
2. **Tag name:** `X.Y.Z-rc.1`, for example `3.4.0-rc.1`. The version is the one in the `version` file, and the number after `rc.` starts from 1.
3. **Create from:** `release/N`.
4. **Message:** `X.Y.Z release candidate 1`.
5. Select **Create tag**.

Or, from the terminal:

```bash
cd apps/<app>
git fetch origin
git tag -a X.Y.Z-rc.1 -m "X.Y.Z release candidate 1" origin/release/N
git push origin refs/tags/X.Y.Z-rc.1
```

The candidate contains everything that is on `release/N` at that moment.

**What you should see:** in **Build > Pipelines**, a pipeline whose name is the tag. Its jobs run in this order:

| Job | What it does |
| --- | --- |
| `atom-ci-release-tag` | checks the tag. If it is wrong, nothing else runs |
| the checks | the same as on `release/N`, all over again |
| `atom-ci-rc-build` | builds the image `backend:X.Y.Z-rc.1`, once |
| `atom-ci-rc-evidence` | stores the release evidence. It creates no Release: **Deploy > Releases** shows stable releases only |
| `atom-ci-rc-deploy` | installs the candidate on the test server |
| `atom-ci-promote` | does nothing yet: it waits for step 5. The pipeline is green without it |

Open the log of `atom-ci-rc-deploy`. It names the candidate and every test installation it went to. If the app has no test server, it says `No deploy was made`: that is fine, the image is published and the testers need to be told how to try it.

If a job is red, go to [Red, so do this](#red-so-do-this).

## 3. Write the release ticket

*Who: the developer who prepared the version.*

The testers need one place to read what to try and to write their answer. Find the address of the test server: the log of `atom-ci-rc-deploy` names a file for each test installation, such as `<provider>/<installation>.env`. Open that file in the app's repo, under `vendor/deploytargets/`: `FRONTEND_DOMAIN` is the address of the frontend, if the app has one, and `BACKEND_DOMAIN` the address of the app itself.

Open the app itself and check that its login page shows version `X.Y.Z`. It never shows the `-rc.1` part: which candidate is installed is in the same log.

Then create a ticket in the app's tracker (the Tracker section of your [WORKSPACE.md](../../../WORKSPACE.md) says where), with:

- the title `Release X.Y.Z`;
- the candidate to try, written in full: `X.Y.Z-rc.1`;
- the address to try it at;
- the tickets it contains. This lists the commits since the last stable release, for which you give the tag:

```bash
git fetch origin --tags
git log --oneline <last stable>..X.Y.Z-rc.1
```

One release has one ticket, however many candidates it takes.

## 4. The testers try it

*Who: the testers.*

They try the tickets in the list, on the test server, and write the result on the release ticket.

**If all is good,** they write their OK and name the exact candidate, for example: `OK for 3.4.0-rc.1`. An OK without the candidate's name is not enough: ask which one they tried. Go to step 5.

**If they find a problem,** the fix becomes the next candidate of the same version:

1. Open a ticket for the problem, fix it and merge it into `release/N` like any other ([From a ticket to release/N](ticket-to-merge.md)). **Leave the `version` file alone:** `X.Y.Z` is not released yet.
2. When `release/N` is green, a Maintainer creates `X.Y.Z-rc.2` as in step 2.
3. When its pipeline is green, write on the release ticket that `X.Y.Z-rc.2` replaces `X.Y.Z-rc.1`, and what changed.
4. The testers start again from the new candidate. An OK for `rc.1` says nothing about `rc.2`, and `rc.1` can no longer be promoted.

Never move a candidate's tag to another commit: a candidate that was built never changes. Always create the next one.

The only reason to change the version is that what was merged since needs a higher one, such as a new `feat` in a version that only had fixes: merge the higher version it needs ([Commits and version bumps](commits-and-versions.md#from-commits-to-the-next-version)) and start again from its `rc.1`. The old version is simply never promoted.

### An urgent fix

There is one line to follow, so an urgent fix takes the same road, without waiting for other tickets ([Batched releases](../rules/batched-releases.md)):

- **A version is under test:** the fix goes out with it, as its next candidate. The testers' OK is for the whole candidate. If another change in it can't be accepted in time, take that change out of `release/N` with a merge request that reverts it, then create the candidate.
- **Nothing is under test:** merge the fix, then release the next version from step 1. Everything else already merged on `release/N` goes out with it, and counts for the version number.

## 5. Promote it to stable

*Who: a Maintainer, once the testers' OK for this exact candidate is on the ticket.*

1. In GitLab, open **Build > Pipelines** and select the pipeline of the accepted candidate, `X.Y.Z-rc.N`. Check that it is green. "Passed with warnings" is fine too: some jobs only report.
2. Select the **name** of the job `atom-ci-promote`, not its play button: the button starts it without asking for the ticket.
3. In the form, add a variable: key `TICKET`, value the reference of the release ticket, for example `#123` or its link.
4. Select **Run job**.

If you started it without the ticket, nothing happened. On the job's page open the list next to the retry button, choose **Retry job with modified values**, add `TICKET` and select **Run job again**.

**What you should see:** the log ends with these lines, and the job is green:

```
1. Image: backend:3.4.0 is backend:3.4.0-rc.2, sha256:...
2. Evidence: ... files under 3.4.0
3. Tag and Release: 3.4.0

3.4.0 is released: https://gitlab.example.com/<app>/-/releases/3.4.0
```

Then look at **Deploy > Releases**: the release `X.Y.Z` names the candidate, the image's digest, who promoted it and the ticket, and has the release evidence attached.

The image is not built again: customers get exactly what the testers tried. The stable tag comes last, so when you see the Release, everything else is in place.

**Never create the stable tag yourself,** even if GitLab lets you. It publishes nothing, and it gets in the way of the promotion.

**If the job stops halfway, start it again,** and do it before anyone creates another candidate of that version. It goes on from where it stopped. Starting it again after a finished promotion changes nothing.

## 6. Give it to the customers

An installer takes stable releases only, never a release candidate. To give a customer the new version, change its installer's repo, on a branch and with a merge request like any other change:

1. Set the app's image to the new version, pinned by tag and digest: `<image>:X.Y.Z@sha256:<digest>`. The digest is in the Release, on the line "Image digest".
2. Merge it when green, and release the installer the way its own `CLAUDE.md` or README says.
3. On the customer's side, the installer's update script applies it.

Which customers run which app is in the Customers section of your [WORKSPACE.md](../../../WORKSPACE.md), and where the installers are is in its Repos section.

### A cloud installation

Some apps are also installed on a production server directly from GitLab. You can tell because the stable tag `X.Y.Z` gets a pipeline of its own in **Build > Pipelines**, with one job, `atom-ci-production-deploy`. The pipeline stays blocked until a Maintainer opens it and starts that job: choose the moment, because it updates production. It installs the promoted image, and refuses a version that no promotion released. Without a production server the stable tag has no pipeline, and there is nothing to do. To add one: [Enable a production deploy](../maintaining/release-mechanism.md#enable-a-production-deploy).

## 7. Close the release

1. Close the release ticket and the tickets it contains, naming the version that ships them.
2. Put the checkout back on the release line: `git switch release/N`, then `git pull --ff-only`.
3. From the Workspace's root, run `thecore-workspace sync`.

## Red, so do this

Open the red job and read the end of its log: it says what is wrong and what to do. This table says the same with more context. Two things are always true:

- **Retry or next candidate?** When the cause is outside the code (network, server, GitLab), retry the same job: no new tag is needed. The one exception is a candidate created [before its tags were protected](#before-the-first-candidate-of-an-app). When the code must change, merge the fix and create the next candidate.
- **Nothing reaches a customer** from a red pipeline.

### The tag: `atom-ci-release-tag`

After any refusal **delete the refused tag first**, in **Code > Tags**. If you made it from the terminal, delete your own copy too, or git would send the old one again: `git tag -d <tag>`. Nothing was built from it, so you can use the same name again.

| The log says | What happened | Do this |
| --- | --- | --- |
| `is not a release candidate tag` | the tag is not written as `X.Y.Z-rc.N`: `3.4.0-rc1`, `v3.4.0-rc.1` and `3.4.0-rc.0` are all wrong | create it again in the form the log shows |
| `is not on release/3` | the tag was created from another branch | merge that work into `release/N`, wait for green, and create the tag from `release/N` |
| `the version file says ..., the tag ...` | the tag and the `version` file name two different versions | to release the version in the file, use it in the tag. To release the one in the tag, first merge it into the `version` file |
| `there is no version in the file` | the `version` file is missing or empty | do step 1, then create the tag |
| `is already a stable release` | that version is already released, and never changes | do step 1 with a new version |
| `could not be checked` | GitLab did not answer: the tag may be right | don't delete it. Retry the job |

Two cases have no red job at all:

- **GitLab refuses to create the tag:** you are not a Maintainer. Ask one.
- **The candidate's tag you just created has no pipeline:** it is not written as `X.Y.Z-rc.N`, or the app does not use this mechanism ([check](#before-you-start-does-this-app-release-this-way)). Delete that tag. **Never delete a stable tag `X.Y.Z` for this reason:** most of them have no pipeline, and its Release would be deleted with it.

### A check

| What you see | Do this |
| --- | --- |
| a job stopped for a network fault or a busy server | retry it |
| a test, the style check, Brakeman, the licence gate, the SBOM, the ATOM pins or the practices check is red | fix it on a ticket, merge it, create the next candidate. What the checks are for: [Full CI](../rules/full-ci.md) |
| `secret_detection` is red | a password or key is in the repo. Deleting the line is not enough: follow [Secrets](../rules/secrets.md), then create the next candidate |
| `atom-ci-security` reports a vulnerable gem that was fine at the merge | the vulnerability was published since. Update that gem (`bundle update <gem> --conservative`), merge it, create the next candidate |
| `atom-ci-conformance`: `still releases on its own` | the app's CI file still builds, releases or deploys by itself. Do what the log says for each job it names ([more](../maintaining/release-mechanism.md#the-conformance-check)), merge, create the next candidate |

### The build and the evidence: `atom-ci-rc-build`, `atom-ci-rc-evidence`

| The log says | What happened | Do this |
| --- | --- | --- |
| `The build of ... failed` | the reason is above that line | a network or registry fault: retry the job. An error in the code: fix it, next candidate |
| `is not in the registry: retry this job`, `could not be checked` or `No image SBOM of` | GitLab, its registry or the image scanner did not answer as expected | retry the job |
| `No gem SBOM of this version, no image` | the report of `atom-ci-sbom` is missing or expired | retry `atom-ci-sbom`, then this job |
| `This job's image is older than release candidates` | the server that runs the jobs has an old copy of the Thecore image | ask whoever looks after the runners to update it, then retry the job |
| `was already made from commit` | the tag was deleted and created again on another commit, after its build had started | delete the tag, create the next candidate |
| `The evidence of ... is already stored with other content` | a check was run again after the evidence was stored | create the next candidate |

### The test deploy: `atom-ci-rc-deploy`

| The log says | What happened | Do this |
| --- | --- | --- |
| `LABS_CREDENTIALS_TOKEN is not set`, even if `The deploy failed` and "retry this job" follow | the candidate was created before the tags were protected, or the group's variable is missing | [check the protections](#before-the-first-candidate-of-an-app). If they were missing, add them and create the next candidate. If they were there, ask an Owner of the GitLab group to set the variable, then retry the job |
| `The deploy failed` | the test server could not be reached, or the app did not start there. The reason is above that line | fix the server (network, disk space), then retry the job. If the app itself does not start, fix it, next candidate |
| `is superseded by` | a newer candidate of this version exists, and the testers keep that one | nothing: go on with the newer one |
| `has ... <installation>.env files: a target has one` | a folder in `vendor/deploytargets/` has no `.env` file, or more than one | give each installation its own folder with one `.env`, or turn that target off by renaming its `docker_dev_host` to `docker_dev_host.disabled`. Merge, next candidate |
| `The tags of this project could not be read` | usually, GitLab did not answer | retry the job. If it says the same again, the fault is not a passing one: open an issue on [the CI line](https://github.com/gabrieletassoni/thecore/issues) with the error, without the names of your apps and servers because it is public, and retry when it is fixed |

Until this job is green the candidate can't be promoted: GitLab shows `atom-ci-promote` as skipped, and answers "Unplayable Job" to whoever starts it.

### The promotion: `atom-ci-promote`

A refusal changes nothing. To start the job again, use **Retry job with modified values** and check that `TICKET` is still there.

| The log says | What happened | Do this |
| --- | --- | --- |
| `no ticket was given` | the job was started without `TICKET` | start it again with `TICKET`, as in step 5 |
| `not every blocking job of this pipeline is green` | a check or the test deploy is red, or still running. The log names it | wait for it or retry it, then start the promotion again. If the code must change: next candidate |
| `is superseded by` | a newer candidate of this version exists | have the testers accept the newest one, and promote it from its own pipeline |
| `was deleted: it is not a candidate any more`, or the tag `is now on commit` another one | someone deleted the candidate's tag, or moved it | create the next candidate, have it tested |
| `is not higher than the last stable version` | a higher version was released in the meantime | release a new version, from step 1 |
| `is already released, and not from` this candidate | the version already has a Release. Open it in **Deploy > Releases** | if it says "Promoted from the release candidate the testers accepted", it is genuine: leave it, and release a new version if you need one. If a person made it by hand, delete the tag `X.Y.Z` in **Code > Tags** (its Release goes with it), then start the promotion again |
| `it was made by hand` | someone created the stable tag `X.Y.Z` on another commit | delete the tag `X.Y.Z` in **Code > Tags**, start the promotion again |
| `the registry has no image` | the candidate's image was deleted | create the next candidate, have it tested |
| `is not the image that was tested` | someone pushed another image over the candidate's | find out who, then create the next candidate and have it tested |
| `the evidence is not complete` | part of the release evidence is missing | create the next candidate, have it tested |
| `already exists with another digest`, or a file `with other content` | something is already published as `X.Y.Z`, for example by a promotion that stopped halfway before a newer candidate was made | nothing is overwritten: release a new version, from step 1 |
| `was released with the image ..., and the registry now has` another | someone changed the image of a stable release | find out who. To give customers a good image, release a new version |
| `ATOM_CI_PROMOTION_TOKEN is not set`, or `GitLab refused the promotion token` | the group's token is missing, expired or revoked, or the candidate was created before the tags were protected | ask an Owner of the GitLab group to do what the log says ([more](../maintaining/release-mechanism.md#it-is-missing-refused-or-expired)), then start the job again. If the tags were not protected, [protect them](#before-the-first-candidate-of-an-app) and create the next candidate |
| `because the job stopped` | GitLab or its registry did not answer | start the job again: it goes on from where it stopped |

### Other jobs that point here

- **`atom-ci-production-deploy`:** each refusal says what to do. If a person created the stable tag, delete it, start `atom-ci-promote` again in the accepted candidate's pipeline, and deploy from the pipeline of the new tag; if a higher version is stable already, release a new version instead. If the deploy itself failed, fix the server and retry the job.
- **The nightly protection audit:** it reports settings of the GitLab project, not your release. What each finding means is in [The release mechanism](../maintaining/release-mechanism.md#the-nightly-audit).

## Release an app on the previous mechanism

Only for the apps whose CI file does not include `host-release.yml` yet:

1. Prepare the version as in step 1, but **don't merge it until you mean to release**: the merge builds the image, installs it on the test server and creates the stable tag `X.Y.Z`.
2. After the merge, check that the pipeline of `release/N` is green, and that **Deploy > Releases** shows `X.Y.Z`.
3. Write the release ticket and have the testers try it, as in steps 3 and 4, before you give it to any customer. Here "stable" says nothing about testing.
4. If they find a problem, the fix is a new PATCH version: `X.Y.Z` already exists.
5. With their OK, go on from step 6. Read the digest from the page of the image in **Deploy > Container registry**.

Don't create a release candidate's tag: nothing would run.

Back to [Releasing](README.md).
