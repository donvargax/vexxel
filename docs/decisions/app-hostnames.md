# The apps' hostnames have a restricted authority of their own

## Problem

Each app should have the root of its own address over HTTPS, also on a machine with no public
domain. Someone has to sign for those names, and a person has to tell their browser to trust the
signer.

## Decision

The server makes a certificate authority for the hostnames, apart from the control door's, and
`vexxel trust` adds it to the person's certificate stores. Its certificate says, in an extension
clients must obey, that it is good for names under `localhost` and the configured domain only, and
for no IP address. When the domains change, the server makes a new authority.
[Apps at their own hostnames](../../README.md#apps-at-their-own-hostnames) says how to use it.

## Not chosen

- **An unrestricted local authority**, the simplest choice, which
  [mkcert](https://github.com/FiloSottile/mkcert/blob/v1.4.4/cert.go) ships: its root has no name
  constraints. Whoever copied such a key could pass for any site to a browser that trusts it.
  Against mkcert: **not measured**. A related test: several clients
  [refused certificates for other names](../../README.md#apps-at-their-own-hostnames) signed with
  Vexxel's key.
- **The control door's authority.** It has no such restriction.

## Tradeoff

- Every computer and client has to be told to trust the authority, and again when it is replaced.
- The authority's key is on the server, where a [native app can read it](native-apps.md).
- There is no renewal and no certificate from a public authority yet
  ([limits](../../README.md#limits)).

## Held by

The [hostname scenarios](../../pkg/vexxeld/features/hostnames.feature). None of them checks that a
client refuses a certificate for another name.
