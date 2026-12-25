# Portage for Debian

This project is a ready made pipeline of Portage packages to Apt packages.
You can use it to easily get access to packages in Gentoo Overlays on Debian/Ubuntu.

You will have to set it up on a Debian derivative,
which will be responsible for compiling,
repackaging and distribution.

---

> [!TIP]
> In-dept technical discussion can be found at `documentation/dev-notes.md`.
> This file is to make you hit the ground running.

---

## Server-side Usage

Perform the following steps on a Debian/Ubuntu machine that you plan to
distribute your packages from.

The older the server, the better the binary compatibility.
The older the server, the more painful to get things to compile in the first place.
Choose your poison.

Alternatively,
for a personal-only deployment,
you would perform these steps on the same machine where you want to install Portage packages.

> [!TIP]
> If you have trouble, you can find extra help under `documentation/troubleshooting.md`.

### 1. Bootstrap

Environment setup is streamlined in one script (you'll need root):

```sh
./bootstrap.sh
```

> [!NOTE]
> This covers everything from required system packages,
> go getting yourself a copy of Portage.

> [!WARNING]
> If you move the project directory after the bootstrap,
> that will likely blow your shit smooth off.

### 2. Configure Your Overlay

The repo directory `portage/` serves as the system root for your copy of portage.
You can configure it exactly as you would under Gentoo.
For example,
adjust compiler flags or `USE` flags in `portage/etc/portage/make.conf` as desired.

You could add a package directly,
by placing it under `portage/var/db/repos/overlay/<category>/<pn>/`.

The recommended way to add packages,
is to mirror another overlay.
If you want to have your own overlay,
you are highly advised to manage it separately
and use this project only as a `.deb` translation layer.

To mirror another overlay,
you have to edit `portage/etc/portage/repos.conf/overlay.conf`,
with something resembling the following:
```sh
[my-overlay]
auto-sync = yes
sync-type = git
sync-uri = https://example.com/your-overlay.git
sync-git-clone-extra-opts = --depth=1
```

### 3. Routine Admin Workflow

Hopefully this is the one command you will ever need:
```sh
./update-packages.sh
```

This synchronizes,
complies new or modified packages,
converts them to `.deb`,
and signs and publishes them.

### 4. Server configuration 

Serve `aptly/public/` over HTTP from the project root.

We recommend Lighttpd,
and the repo contains a default configuration that will work:
```sh
sudo lighttpd -D -f lighttpd.conf
```

---

## Client-side Usage

Take the machine you want to install your packages on;
Debian, Ubuntu, Mint, Kali, whatever.
Anything Debian based will most likely work,
as long as the server and the client are from the same millennia and architecture.

The task is identical to adding any other Debian repository:

```sh
REPO_HOST="YOUR-REPO-DOMAIN-OR-IP"
curl --fail --silent --show-error --location http://${REPO_HOST}/repo-signing-key.gpg \
  | sudo tee /etc/apt/keyrings/portage-overlay.gpg >/dev/null

echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/portage-overlay.gpg] http://${REPO_HOST}/ portage main" \
  | sudo tee /etc/apt/sources.list.d/portage-overlay.list >/dev/null

sudo apt update
```
