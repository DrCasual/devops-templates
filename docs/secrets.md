# Secrets in Infisical

[Infisical](https://infisical.com) is a web interface, on your own server, where the values of every app live: one project per app, one environment per deploy. At each deploy the pipeline reads them and writes `<deploy-dir>/.env`. The apps keep reading that file, so nothing changes in their code.

It is optional per project. Without `infisical-project-id`, a deploy works as before with an `.env` you maintain by hand.

**What it does not do:** `.env` still exists on the server, and the runner holds a key to Infisical. Whoever controls the server, or can push a workflow to a repository with a runner on it, can read the secrets.

## 1. Install Infisical (once per server)

It takes about 1.2 GB of memory when idle in our test; Infisical itself advises a server with at least 4 GB. Check what is free with `free -h`.

**Terminal 2** (on the server)
```bash
sudo mkdir -p /opt/infisical && cd /opt/infisical
for f in compose.yaml backup.sh; do sudo curl -fsSLo $f https://raw.githubusercontent.com/DrCasual/devops-templates/v1/infisical/$f; done
sudo chmod 755 backup.sh
[ -e .env ] || sudo sh -c 'umask 077; printf "ENCRYPTION_KEY=%s\nAUTH_SECRET=%s\nPOSTGRES_PASSWORD=%s\n" "$(openssl rand -base64 32)" "$(openssl rand -base64 32)" "$(openssl rand -hex 32)" > .env'
sudo docker compose up -d
```

Show the encryption key and save it in your password manager. Without it, a backup can't be read. Never change it by hand afterwards.
```bash
sudo grep ENCRYPTION_KEY /opt/infisical/.env
```

Back up every night at 03:30, and once now to see it work:
```bash
echo '30 3 * * * root /opt/infisical/backup.sh >/dev/null' | sudo tee /etc/cron.d/infisical-backup
sudo /opt/infisical/backup.sh
```
The backups are on the same disk as Infisical. Include `/opt/infisical/backups` in whatever copies your server elsewhere.

## 2. Open the web interface

Infisical only listens on the server itself, not on the network or the internet. You reach it through ssh.

**Terminal 1** (your Mac; replace `SERVER` with what you normally type after `ssh`)
```bash
ssh -N -L 8200:127.0.0.1:8200 SERVER
```
Leave it running and open <http://localhost:8200>. The first visit creates the admin account, so do this right after installing. Save that password in your password manager too: without a mail server, Infisical can't send a reset link.

## 3. Give the runner access (once per server)

1. In the organization: **Access Control → Machine Identities → Create**. Name `deploy-runner`, the organization role with the least access.
2. Open the identity and choose **Add Client Secret**. Copy the client ID and the client secret.
3. Put them on the server.

**Terminal 2**
```bash
sudo install -o github-runner -g github-runner -m 600 /dev/null /opt/actions-runner/infisical.env
sudo nano /opt/actions-runner/infisical.env
```
```
INFISICAL_DOMAIN=http://127.0.0.1:8200
INFISICAL_UNIVERSAL_AUTH_CLIENT_ID=...
INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET=...
```

## 4. Move an app over

1. In Infisical, create a project for the app. It comes with the environments `dev`, `staging` and `prod`.
2. In that project: **Access Control → Machine Identities → Add Machine Identity to Project**, `deploy-runner`, role **Viewer**.
3. Enter **every** line of the server's `.env` in the matching environment, in the root folder, including `COMPOSE_PROJECT_NAME` and `APP_PORT`. Enter values without the quotes around them. Show the file with `sudo cat /opt/APP.example.be/.env`.
4. Copy the project ID from the project's settings. It is not a secret. Add two lines to the `deploy` job in the app's `staging.yml`, and the same with `prod` in `release.yml`:

```yaml
      infisical-project-id: 00000000-0000-0000-0000-000000000000
      infisical-environment: staging
```

Start with staging. The first deploy compares the names with the existing `.env` and stops, without changing anything, if one is missing in Infisical. It keeps your own file as `.env.before-infisical`; delete that once everything works.

## Changing a value

Change it in Infisical, then run the last deploy again: GitHub → **Actions** → the latest `staging` or `release` run → open the `deploy` job → re-run it. GitHub allows this for 30 days; after that, the value goes along with the next merge or version tag.

If the app doesn't get healthy with the new value, the deploy puts the previous `.env` back and fails. The wrong value is then still in Infisical: correct it before the next deploy.

- **Database passwords:** changing one here does not change it in the database. Postgres only reads it when the database is first created. Run `ALTER ROLE ... PASSWORD` in the database first, then deploy.
- **Not supported in a value:** single quotes, line breaks, and a backslash at the end. The deploy stops and names the secret. A `$` is fine and stays as typed; references to other secrets (`${OTHER}`) are not resolved.

## When Infisical is down

The apps keep running. A deploy gives a warning and goes on with the `.env` from the last time. Only a first deploy, without an `.env`, stops.

If Infisical answers but refuses (wrong key, no access, empty environment), the deploy stops and changes nothing.

## Restoring a backup

On a new server: do step 1, but put the **old** `ENCRYPTION_KEY` in `.env` before `docker compose up -d`. To restore, the database must be empty; the second command below **deletes everything now in Infisical**.

```bash
cd /opt/infisical
sudo docker compose down --volumes
sudo docker compose up -d --wait db
sudo sh -c 'gunzip -c backups/FILE.sql.gz | docker compose exec -T db psql -q -v ON_ERROR_STOP=1 -U infisical infisical'
sudo docker compose up -d
```

## Updating Infisical

Read the [release notes](https://github.com/Infisical/infisical/releases), run `sudo /opt/infisical/backup.sh`, change the version in `/opt/infisical/compose.yaml` and run `sudo docker compose up -d` there. Make the same change in this repository.
