# docai-layout-parser

Turns [Google Cloud Document AI](https://cloud.google.com/document-ai) output into a
nested layout tree, ready for an hOCR-style editor or other downstream tools.

Document AI returns `blocks`, `paragraphs`, `lines` and `tokens` as **flat, separate
lists** on each page. They are linked only through character offsets
(`text_anchor.text_segments`) into `document.text`. This notebook rebuilds the hierarchy:

```
pages
└── page_N            (bbox, orientation, detected_languages)
    └── blocks
        └── block_i
            └── paragraphs
                └── paragraph_j
                    └── lines
                        └── line_k
                            └── tokens
                                └── token_m   (text, confidence, detected_break,
                                               detected_languages, bbox, orientation)
```

## How it works

All the logic is in [`notebooks/docai-parser.ipynb`](notebooks/docai-parser.ipynb):

1. **Get a `Document`.** Either
   - call a processor online with `process_document(...)` (`documentai_v1beta3`), or
   - load a saved JSON response with `documentai.Document.from_json(...)`.
2. **`coordinates_to_rotated_bbox`.** Converts each element's 4-vertex
   `bounding_poly` into `{left, top, width, height, angle}`. The angle comes from the
   top edge, and the box is padded by 1 px on each side.
3. **`get_info_dict`.** Pulls out the text-segment indexes, orientation and bbox for each
   layout element. It adds languages detected with confidence ≥ 0.8 for pages and tokens,
   and text, confidence and break type for tokens.
4. **`set_children`.** Places each element under the parent whose
   `[start_index, end_index]` range contains it. Elements with no matching parent go
   under `block_na` / `paragraph_na` / `line_na`.
5. **`convert_to_namespace_dict`.** Turns the `defaultdict` tree into a nested
   `SimpleNamespace` (`wrapped_dict`) so you can use attribute access, e.g.
   `wrapped_dict.pages.page_1.blocks.block_0`.

## Sample data

`notebooks/samples/` holds input PDFs and the matching Document AI JSON responses for
several processor types:

| Processor | Input | Output |
|---|---|---|
| Pretrained OCR v2.1 (2024-08-07) | `pretrained-ocr.pdf` | `pretrained-ocr-v2.1-2024-08-07_output.json`, `..._premium_output.json` |
| Pretrained Form Parser v2.1 (2023-06-26) | `pretrained-form-parser.pdf` | `pretrained-form-parser-v2.1-2023-06-26_output.json` |
| Pretrained Layout Parser v1.0 (2024-06-03) | `pretrained-layout-parser.pdf` | `pretrained-layout-parser-v1.0-2024-06-03.json` |
| Custom Extractor | `custom-extractor.pdf` | `custom-extractor_output.json` |
| Custom Classifier | `custom-classifier.pdf` | `custom-classifier_output.json` |
| Custom Splitter | `custom-splitter.pdf` | `custom-splitter_output.json` |

The hierarchy builder expects OCR-style output with `pages[].blocks/paragraphs/lines/tokens`.
Every sample here has that shape except the Layout Parser, which returns
`documentLayout` / `chunkedDocument` instead.

## Setup

```bash
python3 -m venv .venv && source .venv/bin/activate
cd 2024-docai-layout-parser
pip install -r requirements.txt
jupyter notebook notebooks/docai-parser.ipynb
```

For **online processing**, set these values in the first cell:

- `GOOGLE_APPLICATION_CREDENTIALS`: path to a service-account key. Keep it outside the
  repo; `.gitignore` excludes common key filenames.
- `project_id`, `location` (`us`/`eu`), `processor_id`, `processor_version`
- `file_path` and `mime_type` of the input document

For **offline use**, skip the `process_document` cell. Point `base_path` / `json_file` at
a file in `notebooks/samples/` (paths are relative to the `notebooks/` folder).

## Known limitations

- `get_info_dict` raises an error if an element has more than one text segment.
- Parent lookup is a linear scan per element (O(n²) per page). This is fine for typical
  pages but slow for very dense ones.

## Origin

Extracted from a private Document AI editor project. Previously published as the standalone repo `sarath-mec/docai-layout-parser`.
