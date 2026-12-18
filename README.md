# Deploy and Host Label Studio on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/label-studio-server?referralCode=sLjDXb&utm_medium=integration&utm_source=button&utm_campaign=label-studio-server)

[Label Studio](https://github.com/HumanSignal/label-studio) is an open-source data labeling tool: people draw boxes on images, tag text, transcribe audio, mark up video and time series or compare model answers in the browser, and you export the result to train or check a model. This template runs the Community edition from its official image, pinned to a release, on its own Postgres database, with the owner's account created before the address opens.

## About Hosting Label Studio

- **Closed from the first second.** Upstream lets anyone who finds a new Label Studio sign up. Here the owner's account is created before the app answers its first request, with a password generated at deploy, and sign-up works only through the invitation link you share from the Organization page.
- **Your data stays yours.** Uploaded files are served only to people who are signed in. Usage analytics and error reports to HumanSignal are on by default upstream; both are off here (`COLLECT_ANALYTICS=true` turns the analytics back on).
- **No way into your private network.** Imports from a URL, webhooks and S3 endpoints that point at a private address are refused, so a member can't use Label Studio to read other services in your Railway project. Serving files from the container's own disk is off.
- **Two services.** Label Studio (nginx in front of uWSGI, as in upstream's production setup) and Postgres, which is reachable only over Railway's private network. Uploads are on one volume, the database on another.
- **A clear page instead of a crash loop.** If a variable can't be used, the volume is missing, the database doesn't answer or the service has too little memory, the domain shows a page that says what to fix. A first install that is interrupted starts again by itself.

## Common Use Cases

- Labeling images, text, audio, video or documents for a training set, alone or with a team
- Reviewing and ranking the answers of a language model
- Correcting a model's predictions, imported together with the data
- A labeling step in a script or pipeline, through the REST API or the Python SDK

## Dependencies for Label Studio Hosting

- Postgres (included)

### Deployment Dependencies

- [Label Studio on GitHub](https://github.com/HumanSignal/label-studio)
- [Label Studio documentation](https://labelstud.io/guide/)
- [Template source on GitHub](https://github.com/two-workspaces/label-studio-server)

### Implementation Details

**Sign in.** Set `LABEL_STUDIO_USERNAME` to your own email address before you deploy (it is read once, on the first start). When the deploy is done, open the domain and sign in with it and `LABEL_STUDIO_PASSWORD` from the service's **Variables** tab. Label Studio sends no password emails; to set a new owner password, change the variable and redeploy. Passwords of other people can be changed by the owner at `/admin/`.

**Invite people.** Open **Organization**, then **Add Members**, and share the link. Resetting the link there ends the old one. The Community edition has no roles: every member can see, change and delete every project in the organization, and can see and share the invitation link. Roles are part of HumanSignal's paid edition.

**Import and export.** Files go through the browser or the API. The largest upload follows the service's memory, because Label Studio holds an upload in memory: 22 MB at 0.5 GB, 102 MB at 1 GB, 200 MB from 1.6 GB. Bigger files belong in S3, Google Cloud Storage or Azure, connected in the project's settings. Label Studio keeps a copy of every export on its volume, so big projects exported often fill it.

**API.** Create a personal access token under **Account & Settings**; Label Studio's Python SDK uses it directly.

**Machine learning backends.** Connect them in the project's settings by their public address. A backend in the same Railway project has a private address, which is blocked; set `ML_BLOCK_LOCAL_IP=false` on Label Studio to allow that.

**Custom domain.** Add it in Railway, then set `LABEL_STUDIO_HOST` to `https://your-domain` and redeploy.

**Good to know.** Sign-in is limited to about 30 tries a minute for each visitor. Profile pictures are the one kind of file that opens without signing in, under a random name. `/version/` and the API description are public, without data. Label Studio 1.23.2 calls itself 1.23.0 in the app; upstream didn't change the number.

**Memory and cost.** Label Studio uses about 0.2 GB at rest on a service of 1 GB or less, and about 0.4 GB on larger ones, where it runs two app processes instead of one; Postgres adds about 0.03 GB. At Railway's usage prices that is about $2.50 to $4.50 a month for memory, plus storage and CPU. It works within 0.5 GB per service: importing 20,000 text tasks and exporting them, and 8 people browsing at once, ran without a process being killed, though an export of that size took about 1 minute 45 seconds. Give it 1 GB or more for larger uploads. `UWSGI_PROCESSES` sets the number of app processes.

**Upgrades.** The template pins a Label Studio release. Each new release is tested and pushed to the template's repository, and Railway offers it to your deploys as an update; the database is migrated before the new version answers.

## Why Deploy Label Studio on Railway?

Railway is a singular platform to deploy your infrastructure stack. Railway will host your infrastructure so you don't have to deal with configuration, while allowing you to vertically and horizontally scale it.

By deploying Label Studio on Railway, you are one step closer to supporting a complete full-stack application with minimal burden. Host your servers, databases, AI agents, and more on Railway.

---

This is an independent community template, not affiliated with or endorsed by HumanSignal. Label Studio is a trademark of HumanSignal, Inc. and is licensed under Apache-2.0; the template's own files are MIT.
