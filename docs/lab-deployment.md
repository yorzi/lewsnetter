# Rails Agent Lab deployment

`deploy/rails-agent-lab` is the deployment branch for the self-hosted lab. It contains the lab's deployment configuration and experiments. `master` follows the official `upstream/master`. Keep public contributions on separate `fix/` or `feat/` branches based on a fresh official `master`. If an experiment produces a reusable fix, cherry-pick or extract it onto its contribution branch, then follow `CONTRIBUTING.md`. After upstream merges it, fast-forward `master` and merge `master` into the deployment branch.

## Update the upstream baseline

The commands below assume `upstream` is the official repository and `fork` is your GitHub fork. The fork's inherited Deploy workflow should remain disabled.

```sh
git fetch upstream master
git switch master
git merge --ff-only upstream/master
git push fork master:master
git switch deploy/rails-agent-lab
git merge master
```

## Deploy a lab commit

The `~/.config/lewsnetter-lab` directory contains machine-local settings. Set `LEWSNETTER_LAB_CONFIG_DIR` to use another directory. Keep `host.yml` and `kamal.env` outside the Git repository.

```yaml
# host.yml
host: vps.example.com
port: 2222
domain: lab.example.com
operator_id: 1
operator_email: operator@example.com
```

Set `RAILS_MASTER_KEY` in `kamal.env` with file permissions `0600`. It must match `/opt/lewsnetter-lab/production.yml.enc` on the VPS, which the containers mount read-only. The existing `lewsnetter_lab_storage` volume contains the operator's database and must be preserved. On a replacement VPS, restore that database before booting the lab.

```sh
bin/rails test
bin/deploy-lab
```

`bin/deploy-lab` requires the deployment branch and a clean tracked tree. It archives the checked commit, builds an image tagged with its SHA on the VPS, and starts both roles with `config/deploy.lab.yml`. For an isolated pre-deployment check, use `bin/deploy-lab --build-only`, then run `script/verify_lab_operator.rb` with `bin/rails runner` in a disposable container from that image. Use `--network none`, a writable temporary `/rails/storage` mount, `db:prepare`, and the lab's production credentials and operator settings. The script requires an empty database. After it passes, use `bundle exec kamal app boot -c config/deploy.lab.yml --version <commit-sha>`.

After deploying, check `/up`, confirm the SHA and running state of both roles, and verify the operator's browser login. The initializer in `config/initializers/lab_operator_only.rb` enforces the existing operator's user ID and email, disables invitation entry points, and permits only that operator's bearer tokens. OAuth clients can still create the internal records needed for provisioning.

The separate Litestream container continues to replicate the same SQLite volume. An application deploy leaves that container and the shared Kamal Proxy in place.
