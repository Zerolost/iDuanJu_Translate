# iOS source compatibility examples

These checked-in examples are for review and legal, controlled compatibility testing. They do not include a general-purpose source collection or private ranking data.

- `classic-source.json` is a public-domain classical text entry. Its presence does not guarantee the source remains online or licensed for other content.
- `legal-animation.m3u` points to the official Mux / hls.js Big Buck Bunny test stream.
- `legal-animation.idjplugin` is a reviewed conversion of that playlist. It is a video plugin bundle, not a novel source, subscription, TVBox engine or JAR runtime.

The converter and fixture-generation scripts are source utilities, not local build/test instructions. Project generation, compilation, native tests and packaging are run through GitHub Actions. Do not upload a restricted source collection or private test fixture to the public repository or CI artifacts without reviewing its license and exposure.

`prepare_rank_fixture.py` writes optional private ranking test data under the gitignored `.fixtures/source-compat/filter-sources.json`. Supply that path explicitly with `STV_COMPAT_COLLECTION` when a separately authorized test runner needs the fixture. The public workflow does not fetch or embed this data by default. Do not redistribute it without source-license review.
