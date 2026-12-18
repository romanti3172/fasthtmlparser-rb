every scraper returns the same records (books: 20, quotes: 10)

Ruby 4.0.9 (x64-mingw-ucrt, no JIT), Nokogiri 1.19.7 (libxml2 2.13.9), Oga 3.5; median time per call

Parse a page:

| Page | fasthtmlparser | Nokogiri HTML4 | Nokogiri HTML5 | Oga |
|---|---:|---:|---:|---:|
| quotes, 11 KB | **456 μs** | 526 μs | 802 μs | 3.14 ms |
| laptops, 38 KB | **1.40 ms** | 1.79 ms | 2.38 ms | 10.11 ms |
| books, 51 KB | 1.54 ms | **1.45 ms** | 3.23 ms | 10.28 ms |
| books x10, 510 KB | 15.47 ms | **14.44 ms** | 31.01 ms | 107.99 ms |
| books without `</li>` `</p>` | 1.97 ms | **1.56 ms** | 2.83 ms | 9.62 ms |

Scrape a page (parse + extract the records):

| Task | Time |
|---|---:|
| books, fasthtmlparser find | 2.26 ms |
| books, fasthtmlparser CSS | 2.48 ms |
| books, fasthtmlparser XPath | 3.05 ms |
| books, Nokogiri HTML4 CSS | 3.13 ms |
| books, Nokogiri HTML4 XPath | 2.74 ms |
| books, Nokogiri HTML5 CSS | 4.57 ms |
| books, Nokogiri HTML5 XPath | 3.88 ms |
| books, Oga CSS | 13.86 ms |
| books, Oga XPath | 14.28 ms |
| quotes, fasthtmlparser find | 834 μs |
| quotes, fasthtmlparser CSS | 881 μs |
| quotes, fasthtmlparser XPath | 1.21 ms |
| quotes, Nokogiri HTML4 CSS | 1.32 ms |
| quotes, Nokogiri HTML5 CSS | 1.55 ms |
| quotes, Oga CSS | 4.66 ms |

`bundle exec ruby bench.rb 2 markdown` (Ruby 4.0.9, x64-mingw-ucrt, no JIT; Nokogiri 1.19.7, libxml2 2.13.9,
reverse_markdown 3.1.0):

Convert a page to Markdown (parse + convert; time, and memory allocated per call):

| Page | fasthtmlparser | reverse_markdown |
|---|---:|---:|
| quotes, 11 KB | 1.89 ms, 95 KB | 5.07 ms (3x), 721 KB |
| laptops, 38 KB | 3.85 ms, 193 KB | 8.45 ms (2x), 1.5 MB |
| books, 51 KB | 5.35 ms, 223 KB | 13.67 ms (3x), 2.1 MB |

`bundle exec ruby bench.rb 2 sanitize` (Ruby 4.0.9, x64-mingw-ucrt, no JIT; sanitize 7.0.4, Loofah 2.25.3,
rails-html-sanitizer 1.7.2):

Sanitize untrusted HTML (parse + sanitize; time, and memory allocated per call):

| Input | fasthtmlparser | sanitize (RELAXED) | Loofah (:prune) | rails-html-sanitizer |
|---|---:|---:|---:|---:|
| a comment, 555 B | 282 μs, 18 KB | 1.28 ms (5x), 196 KB | 1.27 ms (4x), 178 KB | 1.15 ms (4x), 194 KB |
| quotes, 11 KB | 2.77 ms, 129 KB | 10.09 ms (4x), 1015 KB | 13.19 ms (5x), 1.2 MB | 11.26 ms (4x), 1.2 MB |
| laptops, 38 KB | 6.19 ms, 302 KB | 21.53 ms (3x), 2.3 MB | 29.75 ms (5x), 3.4 MB | 25.38 ms (4x), 3.3 MB |
| books, 51 KB | 7.87 ms, 369 KB | 29.53 ms (4x), 2.9 MB | 37.22 ms (5x), 3.5 MB | 40.84 ms (5x), 4.0 MB |

Read the JSON-LD of a page (parse + find the blocks + read them; time, and memory allocated per call; `bench.rb 2
jsonld`, other work running on the machine):

| Page | fasthtmlparser | Nokogiri HTML4 + JSON.parse | Nokogiri HTML5 + JSON.parse |
|---|---:|---:|---:|
| laptops + JSON-LD, 41 KB | 2.66 ms, 115 KB | 3.25 ms (1.2x), 398 KB | 4.53 ms (1.7x), 386 KB |
| books + JSON-LD, 63 KB | 3.86 ms, 167 KB | 3.10 ms (0.8x), 383 KB | 5.66 ms (1.5x), 377 KB |
