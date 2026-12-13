# githubapp

A [GitHub App](https://docs.github.com/en/apps) for Okkama. It covers:

- installation authentication;
- paginated reads of issues and pull requests;
- issue writes (create, comment, label);
- throttling as typed failures;
- verified, deduplicated webhook events.

The package is pure Okkama over std's HTTP client (0.7.5 or later).

```typescript
let app = GitHubApp(app_id: "12345", private_key: key_pem);
let installation = await app.installation_for("acme", "widgets");
let repo = installation.repository("acme", "widgets");
let issues = await repo.issues();                    // every page, pull requests left out
await repo.comment(number: issues[0].number(), body: "Thanks for the report!");
```

## Installation

```toml
[dependencies]
githubapp = { path = "../okkama-github-app", version = "0.1.0" }
```

with this repository checked out beside your project; `blade sync` installs it into `pkg/githubapp`.

## Authentication

`GitHubApp(app_id:, private_key:, base:, client:, timeout:)`:

- `app_id` is the App ID or the Client ID.
- `private_key` is the PEM text of the app's private key. It may be PKCS#1 (`RSA PRIVATE KEY`, the file GitHub gives you) or PKCS#8.

The app signs a JWT with RS256, issued a minute in the past to allow for clock drift and valid for nine minutes. It uses the JWT to ask for an installation token.

You get an installation in one of two ways:

- `installation_for(owner, repo)` finds the installation that covers a repository, and narrows its tokens to that repository;
- `installation(installation_id:, repositories:, permissions:)` takes a known id.

**Keep tokens narrow.** Ask only for what the work needs: name the repositories, and give `Permission(name:, level:)`s such as `Permission(name: "issues", level: "write")`. In the app's settings, grant the app only the permissions your code uses; the quickstart needs read access to issues, pull requests and metadata.

**Tokens stay inside the package.**

- An installation token lasts an hour. It is cached and renewed five minutes before that hour is up, counted on your own clock.
- Tokens go only in the `Authorization` header. They are never returned, and never part of a failure.

## Repositories

`installation.repository(owner, name)` returns a `Repository`:

| Call | API |
|---|---|
| `issues(state:, limit:)` | `GET /repos/:o/:r/issues`, every page, pull requests left out |
| `issue(number)` | `GET /repos/:o/:r/issues/:n` |
| `create_issue(title:, body:, labels:)` | `POST /repos/:o/:r/issues` |
| `comment(number:, body:)` | `POST /repos/:o/:r/issues/:n/comments` (issues and pull requests) |
| `label(number:, labels:)` | `POST /repos/:o/:r/issues/:n/labels`, all labels after |
| `pulls(state:, limit:)` | `GET /repos/:o/:r/pulls`, every page |
| `pull(number)` | `GET /repos/:o/:r/pulls/:n` |

The returned objects:

- an `Issue` has `number()`, `title()`, `body()`, `state()`, `labels()`, `author()` and `url()`;
- a `PullRequest` has `number()`, `title()`, `state()`, `draft()`, `merged()`, `head()`, `base()` and `url()`;
- an `IssueComment` has `id()`, `body()` and `url()`.

**Pagination.** Lists ask for 100 items a page and follow the `Link` header's `rel="next"` until there is none, or until `limit` items have been read. For any other list endpoint, `installation.pages(path, limit)` gives the raw items, and `installation.exchange(method, url, body)` makes any other call.

## Failures and throttling

`GitHubFailure`; each one carries the `X-GitHub-Request-Id` where there is one, and none carries a token:

- `rate_limited(retry_after, reset, request_id)`: a primary limit (403 or 429 with `x-ratelimit-remaining: 0`) or a secondary limit (403 or 429 with `retry-after`). Wait `retry_after` seconds. `reset` is the Unix second the primary limit resets, or 0. Do not retry before then: GitHub may block an integration that keeps hitting the limits.
- `unauthorized(request_id)`: HTTP 401, a wrong app id or key, or a revoked token.
- `forbidden(message, request_id)`: HTTP 403 for another reason, usually a permission the installation lacks.
- `not_found(request_id)`: HTTP 404, also returned when the installation cannot see the repository.
- `invalid(message, errors, request_id)`: HTTP 422, with GitHub's validation errors as JSON text.
- `api(status, message, request_id)`: any other failure.
- `unknown(reason)`: no answer within `timeout`, or a lost connection. A read can be repeated. A write (an issue, a comment) may have happened: look before repeating it.
- `malformed(reason)`: an answer that is not what the API documents, or a key this package cannot read.

## Webhooks

`GitHubWebhook(secret).event(signature, name, delivery, body)` checks a delivery and returns a `GitHubEvent`.

- **Arguments.** `signature`, `name` and `delivery` are the `X-Hub-Signature-256`, `X-GitHub-Event` and `X-GitHub-Delivery` headers; `body` is the **raw** request body.
- **The check.** The signature is HMAC-SHA256 of the body with the webhook secret, compared in constant time.
- **Refusals.** A delivery is refused as `unsigned`, `mismatch` or `malformed`.

A `GitHubEvent` has `name()`, `action()`, `delivery()`, `installation()`, `repository()`, `sender()`, `issue()`, `pull()` and `payload()`.

GitHub can deliver the same event again, and you can redeliver it by hand. `ProcessedDeliveries` remembers the last 10000 delivery ids:

- `first(event)` is true only once per id;
- `forget(event)` lets the next delivery of that id through, after your work failed.

A service with several instances should keep the ids in its database instead.

`GitHubWebhookHandling(webhook:, events:, processed:)` is a ready endpoint for std's HTTP server. For each delivery it answers:

- 401 if the delivery is not signed with the secret;
- 400 if it is not an event;
- 200 at once if the delivery was already processed;
- otherwise 200, after passing the event to your `GitHubEventHandling` once. If your handler throws, the endpoint forgets the delivery and answers 500.

GitHub waits ten seconds for an answer, so enqueue long work.

## Quickstart

`examples/quickstart.ok` reads a repository as the app: the installation that covers it, then its open issues and pull requests, every page.

```sh
GITHUB_APP_ID=12345 GITHUB_APP_PRIVATE_KEY_FILE=app.private-key.pem blade run -- your-org/your-repo
```

`GITHUB_API_BASE` points it at another endpoint, such as GitHub Enterprise Server's `https://HOST/api/v3`, or the tests' fake.

## Tests

```sh
scripts/okkama-tests.sh
```

The script builds a clean Blade project with a copy of this repository and serves the fake GitHub API of `tests/fake.ok` with `tools/fake_server.ok` on 127.0.0.1. The fake checks the app's JWT with the test public key. The script runs the quickstart against the fake and compares its output, then runs these suites:

- installations narrowed to a repository or a permission;
- three pages of issues with a pull request among them;
- pull requests;
- issue writes and a validation error;
- the token cache and its renewal;
- a PKCS#1 key and the same key as PKCS#8 signing the same JWT;
- primary and secondary rate limits, 404, 403 and a timeout, none of them carrying a token;
- a JWT signed for another app;
- a webhook endpoint with duplicate deliveries, a forged signature, and work that fails and is redelivered.

The signature check also uses GitHub's documented example vector.

The key in `tests/keys.ok` is a throwaway made with `openssl` for the tests. It was never registered with GitHub. No real key is used, and nothing beyond 127.0.0.1 is contacted.

A live test is opt in, and needs a disposable setup:

1. Register a test app with read-only permissions on a throwaway account or organization.
2. Install it on one empty repository.
3. Run the quickstart against that repository.

Never point it at a production app or repository.

## License

Licensed under either of

- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or <https://www.apache.org/licenses/LICENSE-2.0>)
- MIT license ([LICENSE-MIT](LICENSE-MIT) or <https://opensource.org/licenses/MIT>)

at your option.

Unless you explicitly state otherwise, any contribution intentionally submitted for inclusion in this package by you,
as defined in the Apache-2.0 license, shall be dual licensed as above, without any additional terms or conditions.
