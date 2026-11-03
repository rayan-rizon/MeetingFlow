# Third-party asset licenses

## Bootstrap Icons

The Apple logo paths in `web/components/auth/auth-form.tsx` and
`windows/MeetingFlow.WinUI/Controls/AuthFormView.xaml` are adapted from
[Bootstrap Icons](https://github.com/twbs/icons/blob/main/icons/apple.svg).
Apple trademarks remain the property of Apple Inc.

```text
The MIT License (MIT)

Copyright (c) 2019-2024 The Bootstrap Authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.

```


## Neural AEC development preview

The optional preview embeds Microsoft's ICASSP 2022 AEC baseline model from
AEC-Challenge commit f72bce1fbde4c0de466f26dbf2b8c81538b87877 (MIT).
Model provenance and SHA-256 are in shared/crates/core/resources/neural-aec/README.md.
The local Rust inference implementation uses tract-onnx 0.22.5 and rustfft 6.4.1.
Their notices and the Microsoft license are bundled under Resources/ThirdParty
on macOS and Assets/ThirdParty on Windows. The preview is disabled by default.
