[![Build and publish Docker image](https://github.com/thematchless/bump-image-version-action/actions/workflows/build.yml/badge.svg)](https://github.com/thematchless/bump-image-version-action/actions/workflows/build.yml)

# Bump docker image version on a remote host
This repository contains an GitHub action to bump up a docker image version specified in your docker-compose stack.

## Requirements for this GitHub Action to work
- your remote server must be accessible via ssh and is reachable
- you have a ssh private key to authenticate via ssh
- you have saved your private key and the host key fingerprint of your server to the GitHub project secrets

## Configuration options for the action

|      required      | key                     | example                                                                                                                                                                          | default            | description                                                                                    |
|:------------------:|-------------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|--------------------|------------------------------------------------------------------------------------------------|
| :white_check_mark: | remote_docker_host      | thematchless@fancyServer.de                                                                                                                                                      |                    | username@host                                                                                  |
| :white_check_mark: | ssh_private_key         | -----BEGIN OPENSSH PRIVATE KEY----<br>UgAAAAtzc2gtZWQyNTUxOQAAACALBUg<br>UgAAAAtzc2gtZWQyNTUxOQAAACALBUg<br>UgAAAAtzc2gtZWQyNTUxOQAAACALBUg<br>-----END OPENSSH PRIVATE KEY----- |                    | private key in PEM format                                                                      |
| :white_check_mark: | service_name            | super-fancy-react-app                                                                                                                                                            |                    | name of the service inside of the compose file                                                 |
| :white_check_mark: | deploy_path             | /home/thematchless/stack-1                                                                                                                                                       |                    | path which contains your compose file on the remote host                                       |
| :white_check_mark: | args                    | up -d                                                                                                                                                                            |                    | arguments how to start your service                                                            |
|        :x:         | stack_file_name         | docker-compose.yaml                                                                                                                                                              | docker-compose.yml | name of the compose file                                                                       |
|        :x:         | remote_docker_port      | 1337                                                                                                                                                                             | 22                 | ssh port on the host                                                                           |
|        :x:         | pull_images_first       | true                                                                                                                                                                             | false              | flag to force the image pull before starting                                                   |
| :white_check_mark: | remote_host_fingerprint | SHA256:abc123def456...,SHA256:def456ghi789...<br>SHA256:abc123def456... SHA256:def456ghi789...<br>SHA256:abc123def456...\nSHA256:def456ghi789... |                    | One or more SSH host key fingerprints for verification. Separate multiple fingerprints by comma, whitespace, or newline. Required unless `insecure_skip_host_key_check` is `true`. |
|        :x:         | insecure_skip_host_key_check | true | false | Connect **without** verifying the host key. Not recommended: allows man-in-the-middle attacks. |


## Example GitHub action task
```yaml
- name: Deploy on Remote Server
  uses: thematchless/bump-image-version-action@v7
  with:
    remote_docker_host: thematchless@fancyServer.de
    ssh_private_key: ${{ secrets.REMOTE_SSH_PRIVATE_KEY }}
    service_name: super-fancy-react-app
    deploy_path: /home/thematchless/stack-1
    args: up -d
    pull_images_first: true
    remote_host_fingerprint: ${{ secrets.REMOTE_HOST_FINGERPRINT }}
```

## Security notes
- **Pin the action to a commit SHA** instead of a tag, e.g. `thematchless/bump-image-version-action@<commit-sha> # v7`. Tags can be moved; a SHA cannot. Dependabot keeps SHA pins up to date.
- **Host key verification is mandatory** since v7. Only host keys matching `remote_host_fingerprint` are trusted for the connection. Without a fingerprint the action fails unless you explicitly set `insecure_skip_host_key_check: true`.
- **Inputs are validated** before anything runs on the remote host:
  - `remote_docker_host` must be `user@host`, `remote_docker_port` a number.
  - `service_name` may only contain letters, digits, `.`, `_` and `-`.
  - every word in `args` may only contain letters, digits and `._:/=,@+-` (no shell metacharacters).
  - `deploy_path` and `stack_file_name` are quoted for the remote shell.
- Don't pass untrusted data (e.g. branch names or PR titles from `github.event`) into the inputs anyway.
- The private key only lives in a temporary directory inside the action container and is removed when the action exits, also on failure. It is never written to the runner's `$HOME`.
- Use a dedicated deploy user on the server whose key can only do what the deployment needs.

## Migrating from v6 to v7
- `remote_host_fingerprint` is now required. If you really want to connect without verification, set `insecure_skip_host_key_check: true`.
- `ssh_public_key` is not used anymore and can be removed.
- `pull_images_first` must be `true` or `false`.
- `args` containing shell metacharacters (`;`, `&&`, `|`, `$`, quotes, ...) are rejected.
- The pull step now uses `stack_file_name` as well (before it always used the default `docker-compose.yml`).

## How to get your SSH host fingerprint
You can get the fingerprint of your remote host by running:

```sh
ssh-keyscan -p <port> <host> | ssh-keygen -lf -
```

**Best practice:** For maximum security, run the following command directly on your server to get the real host key fingerprint (to avoid man-in-the-middle attacks):

```sh
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```
(Or use the appropriate key file for your setup, e.g. `/etc/ssh/ssh_host_rsa_key.pub`)

**Multiple fingerprints:**
If your server uses multiple host keys (e.g. ED25519 and RSA), or you want to allow several fingerprints, you can provide multiple fingerprints in the secret. Separate them by comma, whitespace, or newline. Example:

```
SHA256:abc123def456...,SHA256:def456ghi789...
```
```
SHA256:abc123def456... SHA256:def456ghi789...
```
```
SHA256:abc123def456...
SHA256:def456ghi789...
```

Copy the SHA256 fingerprint(s) and save as a GitHub secret (e.g. REMOTE_HOST_FINGERPRINT). This will be used to verify the identity of your remote server before any SSH command is executed.

## License
This project is licensed under the MIT license. See the [LICENSE](LICENSE) file for details.
