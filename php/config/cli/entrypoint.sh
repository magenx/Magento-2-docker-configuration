#!/bin/sh
set -e

# Arguments go to the command as they are, never re-parsed by a shell: a value
# with spaces, quotes, &, ; or $ reaches bin/magento, n98-magerun2 or composer
# intact and runs nothing. For ${VAR} expanded from the container environment,
# use: doco run --rm --entrypoint /bin/sh magento -c '...'

case "$1" in
  # n98 <args>: n98-magerun2
  n98)
    shift
    exec php /usr/local/bin/n98-magerun2 "$@"
    ;;
  # composer <args>: composer
  composer)
    shift
    exec php /usr/local/bin/composer "$@"
    ;;
esac

# For any other command, default to bin/magento
exec php bin/magento "$@"
