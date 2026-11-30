# SpaceKeeper

SpaceKeeper adapts the Space reader, window traits, runtime-checked move bridge and Mission Control targeting from [LayoutKeeper](https://github.com/tumingke0/LayoutKeeper/tree/264487c4d89f0b80631dd0334d553c0923930bba), copyright 2026 LayoutKeeper contributors. This reduced implementation is distributed under GPL-3.0-only. See LICENSE.

## yabai

LayoutKeeper (formerly SpacePort) does not include yabai source code. The window-candidate heuristic in
`Sources/LayoutCore/WindowDiscovery.swift` (`WindowServerTraits.looksLikeDocumentWindow`,
`isOrderedIn`, `minimizedHint`) re-expresses WindowServer tag/attribute bit meanings
observed by yabai (`src/space.c`, window list filtering). The notice is reproduced to credit that work.

Project: https://github.com/koekeishiya/yabai

```
The MIT License (MIT)

Copyright (c) 2019 Åsmund Vikane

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
