# PurserKit

The Swift package behind the native [Purser](https://github.com/mlamoure/purser) apps for Mac,
iPhone and iPad. It holds everything that has no interface: the API client, connecting and signing
in with certificate pinning, live reads, every page's model, how values and words are written, chart
models, and a synthetic backend for tests and previews.

An app draws. This package decides what there is to draw, and shows the server's figures as they
are.

- macOS 26, iOS 26 and iPadOS 26 or later; Swift 6.
- One release of the package supports one release of the Purser server: `info.version` in
  `api/openapi.json`.

## Use it in an app

The package has two products. `PurserKit` is what an app builds on; `PurserAPI` is the generated
client, for the few places that name one of its types.

Pin an exact revision, so that every checkout builds the same code:

```swift
.package(url: "<this repository>", revision: "<full commit id on main>")
```

In Xcode or XcodeGen, add the repository's address and the same revision. An app that wants to work
on both at once points its project at a local checkout instead; Purser for Mac does so with
`PURSERKIT_PATH=../purser-kit-swift scripts/check`.

The scripts in `scripts/lib` are shared: the app's own scripts source and run them from the revision
it pins.

## Work on it

```sh
scripts/bootstrap        # names what this Mac is missing
scripts/check            # the gate: format, tests, the client is current, builds for iPhone and iPad
```

It needs a Mac with Xcode 27 and its iOS platform, and Python 3.10 or later.

## Regenerate the client

`Sources/PurserAPI` is generated from `api/openapi.json`, an exact copy of the file of the supported
server release. For a new release, replace that file and run:

```sh
scripts/generate-api
```

`api/prepare.py` first rewrites what the generator cannot read; the generator's version is pinned in
`api/generator`. Never edit `Sources/PurserAPI` by hand.

## Synthetic answers

`Sources/PurserKit/Synthetic/Fixtures` holds answers recorded from a server with made-up data. The
tools that record them are in the Purser for Mac repository, beside the synthetic server they need.

## Licence

[PolyForm Noncommercial 1.0.0](LICENSE), as the Purser server.
