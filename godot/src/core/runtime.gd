extends EndstepRuntime
## Autoload `Runtime`: avvia il core Rust e consegna i suoi eventi sul thread principale.
## Deve restare il primo autoload: gli altri servizi lo usano già in `_ready`.
