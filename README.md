# ok_pak_index

The index of the pak builders that [OpenKumite](https://github.com/openkumite/openkumite) can download: `index.json`, with
every version of each builder, where its file is and its SHA-256. OpenKumite reads it at the start and every hour. The
files themselves are GitHub releases of the builders' own repositories; `web` is their copy for browsers.

- **A new version** comes by itself: a workflow finds the release, checks its file, and merges a pull request.
- **A new builder** is a pull request that adds its `id`, its `repo` and `"releases": []` to `index.json`, in the order of
  the ids. Its versions follow by themselves.
- **A published version never changes.** To withdraw one, delete its release, then its entry here: the
  check of that pull request fails, to be merged knowingly.

An index of your own is the same file at any address: set it in OpenKumite, PAK BUILDERS, INDEX URL.
