# Releasing and auto-publishing

This repository publishes `raw_lib` to pub.dev from GitHub Actions using
pub.dev's OIDC automated publishing. No long-lived pub token is stored in
GitHub.

## One-time setup

### 1. Publish the first version manually

pub.dev only enables automated publishing for packages that already exist.
From a clean checkout:

```bash
flutter pub get
flutter analyze --fatal-infos
flutter test
flutter pub publish
```

Sign in with the Google account that should own the package. This creates
`raw_lib` on pub.dev and makes the Admin tab available.

If the package already exists, skip this step.

### 2. Configure pub.dev automated publishing

Open `https://pub.dev/packages/raw_lib/admin`, find **Automated publishing**,
and choose **Enable publishing from GitHub Actions**:

- Repository: `raunak-dows17/raw_lib_flutter`
- Tag pattern: `v{{version}}`
- Workflow: `publish.yml` (if the form asks for one)
- Environment: `pub.dev` (recommended; this gates publishing behind a GitHub
  Environment approval)

The exact labels in the UI can change, but the values above are the important
ones.

### 3. Create the GitHub Environment

In the GitHub repository:

1. **Settings → Environments → New environment**
2. Name it `pub.dev`
3. Optionally add yourself as a **Required reviewer**
4. Optionally restrict deployment branches/tags to `v*`

The publish workflow passes `environment: pub.dev` to the official
`dart-lang/setup-dart` reusable workflow.

### 4. Protect release tags (recommended)

**Settings → Tags → New rule**

- Pattern: `v*`
- Restrict who can create matching tags to maintainers

This prevents an arbitrary tag push from starting a publish.

### 5. GitHub Actions permissions

No repository secret is required for OIDC publishing. The workflow requests
`id-token: write` itself. If an organization policy blocks OIDC, allow
GitHub-issued ID tokens for this repository.

The `GITHUB_TOKEN` only needs the workflow's explicit `contents: write` for the
GitHub Release job. It is provided automatically.

## Release flow

1. Bump `version:` in `pubspec.yaml`.
2. Add a matching `## <version>` section to `CHANGELOG.md`.
3. Commit and push `main`.
4. Create and push a tag:

```bash
git tag v2.1.1
git push origin v2.1.1
```

The workflow:

1. `verify` — installs Flutter, runs format/analyze/tests, checks that the tag
   equals the pubspec version, checks the changelog, and runs
   `flutter pub publish --dry-run`.
2. `publish` — calls the official OIDC reusable workflow and publishes to
   pub.dev.
3. `release` — creates a GitHub Release with generated notes.

## Testing the pipeline without publishing

Run **Actions → Publish to pub.dev → Run workflow** on `main`. Manual runs set
`test-run: true` in the reusable workflow, so they package and verify the
archive but do not upload to pub.dev.

The `pub.dev` environment approval may still apply to the test run.

## What is needed from the maintainer

- Access to the pub.dev package admin page (or a publisher admin).
- A one-time manual first publish (pub.dev authentication is interactive).
- Creation of the `pub.dev` GitHub Environment, optionally with a required
  reviewer.
- Optional tag protection for `v*`.

No `PUB_TOKEN` secret is needed with OIDC. A token-based fallback is only
necessary if OIDC is unavailable; in that case create a pub.dev token, store it
as `PUB_TOKEN`, and replace the reusable-workflow job with a normal
`dart pub publish --force` step that reads the secret.

## Common failures

- **Tag does not match pubspec version** — `v2.1.0` must pair with
  `version: 2.1.0`.
- **Version already exists** — pub.dev does not allow republishing the same
  version. Bump the version.
- **Automated publishing rejected** — check the repository, tag pattern, and
  environment on the pub.dev Admin tab.
- **Dirty working tree on dry run** — commit before tagging.
