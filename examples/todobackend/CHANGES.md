# TodoBackend, adapted

This is Blood's TodoBackend sample, `bench/everyday/todobackend` from
[anomalyco/blood](https://github.com/anomalyco/blood/tree/427981f4d5a53da52eaa1f70b75170bd23c2de46/bench/everyday/todobackend)
at commit `427981f4d5a53da52eaa1f70b75170bd23c2de46` (Blood 0.0.25). It is MIT licensed,
Copyright (c) 2026 Anomaly: see [LICENSE](LICENSE). `README.md` is the upstream one, unchanged.

For Blood 0.0.27, `package.blood` also grants `sql.sqlite` the `.Random` capability and lists
`html`, which the source names.

The other changes are to paths and addresses, so the app can be served under a prefix such as
`/APP/`:

- **Base URL setting.** At setup the app reads `base-url.txt` from the folder it starts in, such as
  `https://example.com/todo`. A trailing slash and surrounding spaces are dropped. JSON links, the
  page's requests, the HTMX fragment actions and the startup message use it.
- **With no file** it behaves as upstream does: the page's requests stay relative to the site's
  root, and JSON links point at `http://127.0.0.1:3000`.
- A `base-url.txt` that cannot be read, or is not UTF-8, stops the setup with a message.
- Two tests that fetch the page now configure the default address. Their checks are unchanged.

## Using it on Vexxel

Put the file in the app's folder, `DATA/apps/APP/files/base-url.txt`, before you deploy. It is read
once: after editing it, deploy again or restart the server.

Like upstream's, `package.blood` names Blood's packages without a source, so it does not check on its
own: check it inside a Blood checkout, as `README.md` says.
