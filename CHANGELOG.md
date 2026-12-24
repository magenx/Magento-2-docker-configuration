# Changelog

## [2.3.0](https://github.com/magenx/Magento-2-docker-configuration/compare/v2.2.1...v2.3.0) (2026-12-24)


### Features

* Server check script, doco as a command ([#345](https://github.com/magenx/Magento-2-docker-configuration/issues/345)) ([aadbaf3](https://github.com/magenx/Magento-2-docker-configuration/commit/aadbaf3385adf0f82e593ed98878307bded51ddb))

## [2.2.1](https://github.com/magenx/Magento-2-docker-configuration/compare/v2.2.0...v2.2.1) (2026-12-23)


### Bug Fixes

* magento_db.sh imports app/etc/config.php when it changed ([#343](https://github.com/magenx/Magento-2-docker-configuration/issues/343)) ([ecc60c4](https://github.com/magenx/Magento-2-docker-configuration/commit/ecc60c44f542db9868152872b1de83989e00f87a))

## [2.2.0](https://github.com/magenx/Magento-2-docker-configuration/compare/v2.1.0...v2.2.0) (2026-12-23)


### Features

* Images on Docker Hub or any registry, a separate login for the shop's code ([#341](https://github.com/magenx/Magento-2-docker-configuration/issues/341)) ([11bb5f3](https://github.com/magenx/Magento-2-docker-configuration/commit/11bb5f3416540cb2e380480dd3ce5d2cecf69f81))

## [2.1.0](https://github.com/magenx/Magento-2-docker-configuration/compare/v2.0.0...v2.1.0) (2026-12-22)


### Features

* app/etc/env.php of the release links to app/etc/env.php.dist ([#340](https://github.com/magenx/Magento-2-docker-configuration/issues/340)) ([183d926](https://github.com/magenx/Magento-2-docker-configuration/commit/183d926329fc57377933a1322e9c1b2749348eb0))


### Bug Fixes

* docker.sh confirms the database images on the first stack deploy ([#338](https://github.com/magenx/Magento-2-docker-configuration/issues/338)) ([eab6997](https://github.com/magenx/Magento-2-docker-configuration/commit/eab69975aadac7f4e7d14de3d5dd931de6c96b57))

## [2.0.0](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.6.1...v2.0.0) (2026-12-22)


### ⚠ BREAKING CHANGES

* platform images, signed stack bundle and server setup by magenx-deputy-go ([#336](https://github.com/magenx/Magento-2-docker-configuration/issues/336))

### Features

* platform images, signed stack bundle and server setup by magenx-deputy-go ([#336](https://github.com/magenx/Magento-2-docker-configuration/issues/336)) ([96d0dfc](https://github.com/magenx/Magento-2-docker-configuration/commit/96d0dfccb616ab196342131e7fa3c267cec5d23e))

## [1.6.1](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.6.0...v1.6.1) (2026-12-17)


### Bug Fixes

* **images:** PHP 8.4.29, RabbitMQ 4.4.2, cloudflared 2026.12.1, supercronic from source, every dhi.io image repinned ([#333](https://github.com/magenx/Magento-2-docker-configuration/issues/333)) ([562f30b](https://github.com/magenx/Magento-2-docker-configuration/commit/562f30b4ad5218d5d37bf224e76288c359ba7693))

## [1.6.0](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.5.0...v1.6.0) (2026-12-13)


### Features

* **php:** static php-fpm pool, process execution disabled in php.ini, dead PHP settings removed ([#331](https://github.com/magenx/Magento-2-docker-configuration/issues/331)) ([dd0c730](https://github.com/magenx/Magento-2-docker-configuration/commit/dd0c730a772c25451286e357412cea3c27658cef))

## [1.5.0](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.4.0...v1.5.0) (2026-12-12)


### Features

* Varnish 9.1 and Valkey 9.2, every image repinned ([#328](https://github.com/magenx/Magento-2-docker-configuration/issues/328)) ([61195c4](https://github.com/magenx/Magento-2-docker-configuration/commit/61195c4c42699e23bec87961af6266ab415453fc))

## [1.4.0](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.3.1...v1.4.0) (2026-12-12)


### Features

* PROFILER and MAGENTO_ROOT_PATH at start, ADMIN_PATH only in php env, OpenSearch without security plugin ([#325](https://github.com/magenx/Magento-2-docker-configuration/issues/325)) ([bf98c86](https://github.com/magenx/Magento-2-docker-configuration/commit/bf98c866649830d9577e3af80d3419f59d2a506a))


### Bug Fixes

* **nginx:** zstd module 0.90.9 ([#326](https://github.com/magenx/Magento-2-docker-configuration/issues/326)) ([44149e9](https://github.com/magenx/Magento-2-docker-configuration/commit/44149e95125581031fd3ba78538ab7e151f7e7cb))

## [1.3.1](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.3.0...v1.3.1) (2026-12-11)


### Bug Fixes

* **nginx:** nginx 1.31.11 ([#323](https://github.com/magenx/Magento-2-docker-configuration/issues/323)) ([ca7bf49](https://github.com/magenx/Magento-2-docker-configuration/commit/ca7bf495c94f59c96af6531acc45c0160b0d74cd))

## [1.3.0](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.2.3...v1.3.0) (2026-12-11)


### Features

* DOMAIN at start (nginx-runtime), .env.ENV overrides, stack hygiene ([#321](https://github.com/magenx/Magento-2-docker-configuration/issues/321)) ([345b5c3](https://github.com/magenx/Magento-2-docker-configuration/commit/345b5c3a0e3fadc44195731eca67c631b763ed23))

## [1.2.3](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.2.2...v1.2.3) (2026-12-10)


### Bug Fixes

* Enhance access control for media directories ([#318](https://github.com/magenx/Magento-2-docker-configuration/issues/318)) ([10cec84](https://github.com/magenx/Magento-2-docker-configuration/commit/10cec84be4e67c45b5b492e35d35b329f6c0c23e))
* Update media.conf.template for width and height validation ([#320](https://github.com/magenx/Magento-2-docker-configuration/issues/320)) ([12ff0da](https://github.com/magenx/Magento-2-docker-configuration/commit/12ff0dae9cf14e204fe7516b744891fd9d95d414))

## [1.2.2](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.2.1...v1.2.2) (2026-11-26)


### Bug Fixes

* bump base image versions and digests ([#316](https://github.com/magenx/Magento-2-docker-configuration/issues/316)) ([e254edf](https://github.com/magenx/Magento-2-docker-configuration/commit/e254edfa39615c02c3c6ceb7b31f553336d9d98e))

## [1.2.1](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.2.0...v1.2.1) (2026-11-20)


### Bug Fixes

* bump php and opensearch image digests ([#314](https://github.com/magenx/Magento-2-docker-configuration/issues/314)) ([3ddcd1f](https://github.com/magenx/Magento-2-docker-configuration/commit/3ddcd1fe0b3d7da947d25dffaef7f27f0bed8d59))

## [1.2.0](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.1.1...v1.2.0) (2026-11-19)


### Features

* private admin access through Cloudflare Tunnel, with Adminer and the RabbitMQ UI ([#312](https://github.com/magenx/Magento-2-docker-configuration/issues/312)) ([348de47](https://github.com/magenx/Magento-2-docker-configuration/commit/348de473564aac78e1d74cdfe3e8ba066e4ccb54))

## [1.1.1](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.1.0...v1.1.1) (2026-11-09)


### Bug Fixes

* OpenSearch user and health check, build and setup fixes, latest DHI digests ([#309](https://github.com/magenx/Magento-2-docker-configuration/issues/309)) ([c87760a](https://github.com/magenx/Magento-2-docker-configuration/commit/c87760a82f6724c9e3d7f5926b1a70fad35b5752))

## [1.1.0](https://github.com/magenx/Magento-2-docker-configuration/compare/v1.0.0...v1.1.0) (2026-11-05)


### Features

* **ci:** scan release images for CVEs and attach SBOMs ([#306](https://github.com/magenx/Magento-2-docker-configuration/issues/306)) ([b3d499b](https://github.com/magenx/Magento-2-docker-configuration/commit/b3d499b6ac42e183a1a0c00f56dd9928aa378505))
