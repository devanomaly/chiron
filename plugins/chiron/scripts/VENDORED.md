# Vendored code

| File | Upstream | Revision | What | sha256 of the vendored block |
|---|---|---|---|---|
| `omama_vacuity.py`, between the `BEGIN VENDORED BLOCK` and `END VENDORED BLOCK` markers | [devanomaly/omama](https://github.com/devanomaly/omama), `work-order/validate_work_order.py` | `a81c6ec` (the file last changed at `6b713be`) | The vacuity check: from the `# Vacuous first tokens` comment through `vacuity_violations()`, trailing blank lines dropped | `3f1912878165d7be2c3d6715f05a9196cb80d4af9fd0df15a91b32c16b620070` |

Why a block and not the whole file: the validator exits at import when PyYAML is missing, and
`verify_claims.py` needs nothing beyond the standard library.

`tests/run-tests.sh` checks the block's sha256 against the value above, so a local edit fails
the test. Set `OMAMA_SRC` to an Omama checkout and the test also compares the block with that
checkout's validator and warns when upstream has moved.

To re-vendor: extract the same span from the new upstream revision, paste it between the
markers unchanged, and update the revision and sha256 above. Chiron adds `printf` to
Omama's deny-list (`EXTRA_VACUOUS` in `verify_claims.py`) through the vendored segmenter;
drop it here if upstream adopts it.

## License

The vendored block is MIT-licensed:

```text
MIT License

Copyright (c) 2026 Rafael Costa

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
