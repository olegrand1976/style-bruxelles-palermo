# style-bruxelles-palerme

## Build Setup

```bash
# install dependencies
$ npm install

# serve with hot reload at localhost:3000
$ npm run dev

# build for production and launch server
$ npm run build
$ npm run start

# generate static project
$ npm run generate
```

For detailed explanation on how things work, check out the [documentation](https://nuxtjs.org).

## Repli sans GitHub Actions

Décision d'Olivier du 30/11/2026 : GitHub Actions ne sert plus qu'en dernier recours. La voie normale est la chaîne
locale (Z620, dellstation en repli), qui appelle les scripts de `scripts/direct/` (prérequis : git, Docker ; `-h` pour
le détail) :

- `scripts/direct/ci.sh [<sha>] [--statut]` : rejoue le job `quality` de `.github/workflows/ci.yml` (Node 20 : `npm install`, `npm run build`) sur une copie propre du commit, outils dans les images officielles
  de mêmes versions ; `--statut` publie le statut de commit `direct-ci`.
- `scripts/direct/deploy-prod-gcp.sh --commit <sha>` : **production** (Cloud Run `style-bruxelles-palermo-web`, projet premedica-prod-2025), jamais lancée par la chaîne. Affiche les commandes par défaut (`--dry-run`) ; `--appliquer --confirmer-prod` rejoue le job `deploy` de `deploy-gcp.yml` (Cloud Build `infra/gcp/cloudbuild.yaml`) avec les identifiants gcloud de l'opérateur, après contrôle du statut `direct-ci` vert.
- `scripts/direct/coherence_test.sh` (premier job de `ci.sh`) échoue si un workflow change une commande, une version
  ou une variable rejouée, ou ajoute un job : mettre alors les scripts à jour dans le même commit.

## Special Directories

You can create the following extra directories, some of which have special behaviors. Only `pages` is required; you can delete them if you don't want to use their functionality.

### `assets`

The assets directory contains your uncompiled assets such as Stylus or Sass files, images, or fonts.

More information about the usage of this directory in [the documentation](https://nuxtjs.org/docs/2.x/directory-structure/assets).

### `components`

The components directory contains your Vue.js components. Components make up the different parts of your page and can be reused and imported into your pages, layouts and even other components.

More information about the usage of this directory in [the documentation](https://nuxtjs.org/docs/2.x/directory-structure/components).

### `layouts`

Layouts are a great help when you want to change the look and feel of your Nuxt app, whether you want to include a sidebar or have distinct layouts for mobile and desktop.

More information about the usage of this directory in [the documentation](https://nuxtjs.org/docs/2.x/directory-structure/layouts).

### `pages`

This directory contains your application views and routes. Nuxt will read all the `*.vue` files inside this directory and setup Vue Router automatically.

More information about the usage of this directory in [the documentation](https://nuxtjs.org/docs/2.x/get-started/routing).

### `plugins`

The plugins directory contains JavaScript plugins that you want to run before instantiating the root Vue.js Application. This is the place to add Vue plugins and to inject functions or constants. Every time you need to use `Vue.use()`, you should create a file in `plugins/` and add its path to plugins in `nuxt.config.js`.

More information about the usage of this directory in [the documentation](https://nuxtjs.org/docs/2.x/directory-structure/plugins).

### `static`

This directory contains your static files. Each file inside this directory is mapped to `/`.

Example: `/static/robots.txt` is mapped as `/robots.txt`.

More information about the usage of this directory in [the documentation](https://nuxtjs.org/docs/2.x/directory-structure/static).

### `store`

This directory contains your Vuex store files. Creating a file in this directory automatically activates Vuex.

More information about the usage of this directory in [the documentation](https://nuxtjs.org/docs/2.x/directory-structure/store).
