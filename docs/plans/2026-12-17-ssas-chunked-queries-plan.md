# Chunked SSAS Queries Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `xmla_execute` in our fork of the xmla extension can split one DAX or MDX statement into several server queries on the values of a chosen column and return the combined rows.

**Architecture:** A new protocol-layer unit, `xmla::chunking`, holds everything that needs no DuckDB: parsing the chunk column, writing values as query text, wrapping the statement, and the loop that runs the chunks on one session. `AppendRowset` joins the chunks' rows. The DuckDB table function gains five arguments and calls into that unit. Design: `docs/plans/2026-12-17-ssas-chunked-queries-design.md` in `druarnfield/wh2`.

**Tech Stack:** C++11 for the protocol layer (`src/xmla/`), C++17 for the DuckDB-facing file, DuckDB v2.0.1, the fork's own test harness (`test/cpp/harness.hpp`).

---

## Before you start

**Two repositories.**

| Repository | Local path | Branch |
|---|---|---|
| `druarnfield/xmla-extension` (the fork; Tasks 1 to 5) | `/home/user/xmla-extension` | new branch `claude/chunked-execute`, cut from `claude/types-and-names` (`347f118`) |
| `druarnfield/wh2` (Task 6) | `/home/user/wh2` | `claude/vibrant-tesla-2it43d` |

**Rules that apply to every task.**

- No real server, database, table, column or measure names anywhere in either repository: code, tests, docs, commit messages. Use the made-up names in this plan (`Calendar`, `Month Key`, `Shop`, `City`, `Sales`, `Units`).
- In the fork the working tree shows ` M duckdb` (the submodule is checked out at v2.0.1 for header checks). Never commit it. Stage with explicit paths, as each task shows.
- Do not edit anything under `spikes/03-ssas-xmla/container/` in wh2. It triggers a slow build that overwrites the `latest` image.
- Do not open a pull request.
- End every commit message with the attribution lines your session's instructions give.
- The code in this plan was compiled and run in a scratch copy of the fork before the plan was written: the protocol-layer code under `-std=c++11 -Wall -Wextra` with all tests passing (170: the fork's 152 plus the 18 this plan adds), and `src/xmla_functions.cpp` syntax-checked against DuckDB v2.0.1 headers. The DuckDB-facing code has not been run; only a real server can do that (Task 6).

**The test command** (from the fork's root; about 40 seconds):

```bash
g++ -O1 -std=c++11 -Wall -Wextra -Isrc/include -Itest/cpp test/cpp/*.cpp $(ls src/xmla/*.cpp | grep -v gss_context) -o /tmp/xmla_test -lpthread && /tmp/xmla_test | tail -3
```

It ends with a line like `170 case(s), 0 failed`. A compile error or a failed case prints above it; drop the `| tail -3` to see everything.

**What the fork's layers are.** `src/xmla/` and `src/include/xmla/` are the protocol layer: plain C++11, no DuckDB headers, tested without a server through a fake channel (`BytesChannel`) and fake security providers in `test/cpp/`. `src/xmla_functions.cpp` defines the `xmla_execute` and `xmla_discover` table functions and is the only file here that includes DuckDB. A test is a `TEST_CASE("name") { ... }` block using `REQUIRE`, `REQUIRE_EQ` and `REQUIRE_THROWS_EXACTLY`; any `.cpp` under `test/cpp/` is picked up by the command above.

## File map

| File | Change | Responsibility |
|---|---|---|
| `src/include/xmla/chunking.hpp` | create | Declarations for the chunking unit. |
| `src/xmla/chunking.cpp` | create | Column parsing, value literals, grouping, bounds, the placeholder and the two wrappers (Task 1); the chunk loop (Task 3). |
| `test/cpp/test_chunking.cpp` | create | Tests for all of the above. |
| `src/include/xmla/rowset.hpp`, `src/xmla/rowset.cpp` | modify | `AppendRowset` (Task 2). |
| `CMakeLists.txt` | modify | Add `src/xmla/chunking.cpp` to the extension's sources (Task 1). |
| `src/xmla_functions.cpp` | modify | The five arguments, value discovery, the call into the loop (Task 4). |
| `test/sql/xmla_surface.test` | modify | Bind-time errors for the new arguments (Task 4). |
| `website/docs/reference/functions.md` | modify | Reference (Task 5). |
| wh2 `spikes/03-ssas-xmla/patched/Dockerfile`, `patched/README.md`, `HANDOVER.md` | modify | Ship it and record it (Task 6). |

---

### Task 1: The pure chunking functions

Everything that turns a statement and a list of values into query text. No network, no DuckDB.

**Files:**
- Create: `src/include/xmla/chunking.hpp`
- Create: `src/xmla/chunking.cpp`
- Create: `test/cpp/test_chunking.cpp`
- Modify: `CMakeLists.txt` (the source list near line 145)

- [ ] **Step 1: Create the branch**

```bash
cd /home/user/xmla-extension && git checkout claude/types-and-names && git checkout -b claude/chunked-execute
```

- [ ] **Step 2: Write the header**

Create `src/include/xmla/chunking.hpp`. It declares the whole unit, including `ChunkRun` and `ExecuteChunked`, which Task 3 defines.

```cpp
#pragma once

#include "xmla/client.hpp"
#include "xmla/rowset.hpp"

#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace xmla {
namespace chunking {

enum class Language { DAX, MDX };

//! How a chunk value is written into a query.
enum class LiteralKind { TEXT, NUMBER, DATE };

//! The column a statement is split on.
struct ChunkColumn {
	Language language = Language::DAX;
	//! DAX: the table. MDX: the dimension.
	std::string table;
	//! DAX: the column. MDX: the hierarchy.
	std::string column;

	//! `'Table'[Column]` or `[Dimension].[Hierarchy]`, escaped.
	std::string Reference() const;
};

//! DAX for a statement that starts EVALUATE, DEFINE or VAR; MDX for SELECT or
//! WITH. Throws ProtocolError for anything else.
Language LanguageOf(const std::string &statement);

//! Parse `'Table'[Column]`, `Table[Column]` or `[Dimension].[Hierarchy]`.
//! Throws ProtocolError for any other shape.
ChunkColumn ParseChunkColumn(const std::string &text);

//! The values of one chunk as query text: a DAX table constructor
//! `{"a", "b"}`, or an MDX set `{[D].[H].&[a], [D].[H].&[b]}`.
//! A NUMBER must look like a number and a DATE like `YYYY-MM-DD` or
//! `YYYY-MM-DD hh:mm:ss`; otherwise ProtocolError.
std::string RenderValues(const ChunkColumn &column, LiteralKind kind, const std::vector<std::string> &values);

//! Split `values` into runs of `size`, in order. The last may be shorter.
std::vector<std::vector<std::string>> GroupValues(const std::vector<std::string> &values, size_t size);

//! Drop empty values and duplicates, sort as text, and keep those within the
//! inclusive bounds. An empty bound is no bound.
std::vector<std::string> SortAndBound(const std::vector<std::string> &values, const std::string &from,
									  const std::string &to);

//! The statement for one chunk. `{{chunk}}` in the statement is replaced by the
//! values; otherwise a DAX statement's table expression is wrapped in
//! CALCULATETABLE and an MDX statement's cube in a subselect. Throws
//! ProtocolError when the statement cannot be wrapped, or when its language is
//! not the column's.
std::string BuildChunkStatement(const std::string &statement, const ChunkColumn &column, LiteralKind kind,
								const std::vector<std::string> &values);

//! The DAX query that lists a column's values.
std::string DiscoveryStatement(const ChunkColumn &column);

//! "chunk 2 of 9 (202601)" or "chunk 2 of 9 (202601 .. 202603)".
std::string DescribeChunk(size_t index, size_t total, const std::vector<std::string> &values);

//! What ExecuteChunked needs from its caller.
struct ChunkRun {
	//! Opens a new authenticated session, to replace one whose connection dropped.
	std::function<std::unique_ptr<Session>()> reopen;
	//! Called before every chunk. Throw to cancel the run.
	std::function<void()> before_chunk;
	//! A connection failure after this many seconds is a timeout and is not retried.
	double no_retry_after_seconds = 0;
};

//! Run one statement as several queries on `session`, one per group of values,
//! and return the rows of all of them. A connection failure is retried once on
//! a new session, which replaces `session`. Any failure is rethrown as the same
//! error class with the chunk and its running time in front of the message.
Rowset ExecuteChunked(std::unique_ptr<Session> &session, const std::string &statement, const std::string &catalog,
					  const ChunkColumn &column, LiteralKind kind,
					  const std::vector<std::vector<std::string>> &groups, const ChunkRun &run);

}  // namespace chunking
}  // namespace xmla
```

- [ ] **Step 3: Write the failing tests**

Create `test/cpp/test_chunking.cpp`:

```cpp
#include "fake_server.hpp"
#include "harness.hpp"
#include "xmla/chunking.hpp"
#include "xmla/errors.hpp"

#include <memory>
#include <string>
#include <vector>

using namespace xmla;
using namespace xmla::chunking;

static ChunkColumn Dax() {
	return ParseChunkColumn("'Calendar'[Month Key]");
}
static ChunkColumn Mdx() {
	return ParseChunkColumn("[Calendar].[Month Key]");
}
static bool Has(const std::string &text, const std::string &part) {
	return text.find(part) != std::string::npos;
}

TEST_CASE("chunk_column: both shapes parse, anything else is refused") {
	const ChunkColumn a = ParseChunkColumn("'Order Lines'[Qty]");
	REQUIRE(a.language == Language::DAX);
	REQUIRE_EQ(a.table, std::string("Order Lines"));
	REQUIRE_EQ(a.column, std::string("Qty"));
	REQUIRE_EQ(a.Reference(), std::string("'Order Lines'[Qty]"));
	REQUIRE_EQ(ParseChunkColumn(" Shop[City] ").Reference(), std::string("'Shop'[City]"));
	REQUIRE_EQ(ParseChunkColumn("'It''s'[A]]B]").Reference(), std::string("'It''s'[A]]B]"));
	const ChunkColumn m = ParseChunkColumn("[Calendar].[Month Key]");
	REQUIRE(m.language == Language::MDX);
	REQUIRE_EQ(m.Reference(), std::string("[Calendar].[Month Key]"));
	REQUIRE_THROWS_EXACTLY(ProtocolError, ParseChunkColumn(""));
	REQUIRE_THROWS_EXACTLY(ProtocolError, ParseChunkColumn("Shop"));
	REQUIRE_THROWS_EXACTLY(ProtocolError, ParseChunkColumn("[Calendar]"));
	REQUIRE_THROWS_EXACTLY(ProtocolError, ParseChunkColumn("[A].[B].[C]"));
	REQUIRE_THROWS_EXACTLY(ProtocolError, ParseChunkColumn("Shop[City] = 1"));
	REQUIRE_THROWS_EXACTLY(ProtocolError, ParseChunkColumn("Shop[City]) , UPDATE"));
}

TEST_CASE("values render per language and kind, escaped") {
	REQUIRE_EQ(RenderValues(Dax(), LiteralKind::TEXT, {"a", "say \"hi\""}), std::string("{\"a\", \"say \"\"hi\"\"\"}"));
	REQUIRE_EQ(RenderValues(Dax(), LiteralKind::NUMBER, {"202601", "-1.5e3"}), std::string("{202601, -1.5e3}"));
	REQUIRE_EQ(RenderValues(Dax(), LiteralKind::DATE, {"2026-03-01"}),
			   std::string("{(DATE(2026, 3, 1) + TIME(0, 0, 0))}"));
	REQUIRE_EQ(RenderValues(Dax(), LiteralKind::DATE, {"2026-03-01 13:05:09"}),
			   std::string("{(DATE(2026, 3, 1) + TIME(13, 5, 9))}"));
	REQUIRE_EQ(RenderValues(Mdx(), LiteralKind::TEXT, {"a", "b]c"}),
			   std::string("{[Calendar].[Month Key].&[a], [Calendar].[Month Key].&[b]]c]}"));
	REQUIRE_EQ(RenderValues(Mdx(), LiteralKind::DATE, {"2026-03-01"}),
			   std::string("{[Calendar].[Month Key].&[2026-03-01T00:00:00]}"));
	REQUIRE_THROWS_EXACTLY(ProtocolError, RenderValues(Dax(), LiteralKind::NUMBER, {"1) , x"}));
	REQUIRE_THROWS_EXACTLY(ProtocolError, RenderValues(Dax(), LiteralKind::NUMBER, {""}));
	REQUIRE_THROWS_EXACTLY(ProtocolError, RenderValues(Dax(), LiteralKind::DATE, {"March"}));
	REQUIRE_THROWS_EXACTLY(ProtocolError, RenderValues(Mdx(), LiteralKind::DATE, {"2026-13-01"}));
}

TEST_CASE("values group in order, and the last group may be short") {
	const auto g = GroupValues({"1", "2", "3", "4", "5"}, 2);
	REQUIRE_EQ(g.size(), 3u);
	REQUIRE_EQ(g[0].size(), 2u);
	REQUIRE_EQ(g[2].size(), 1u);
	REQUIRE_EQ(g[2][0], std::string("5"));
	REQUIRE_EQ(GroupValues({}, 3).size(), 0u);
	REQUIRE_EQ(GroupValues({"1", "2"}, 0).size(), 2u);
}

TEST_CASE("discovered values are sorted, de-duplicated, and cut by inclusive bounds") {
	const std::vector<std::string> v = {"202603", "", "202601", "202602", "202601", "202604"};
	REQUIRE(SortAndBound(v, "", "") == std::vector<std::string>({"202601", "202602", "202603", "202604"}));
	REQUIRE(SortAndBound(v, "202602", "202603") == std::vector<std::string>({"202602", "202603"}));
	REQUIRE(SortAndBound(v, "202603", "") == std::vector<std::string>({"202603", "202604"}));
	REQUIRE(SortAndBound(v, "", "202512").empty());
}

TEST_CASE("a placeholder is replaced everywhere and nothing else changes") {
	const std::string dax = BuildChunkStatement("EVALUATE FILTER(T, T[k] IN {{chunk}}) -- {{chunk}}", Dax(),
												LiteralKind::NUMBER, {"1", "2"});
	REQUIRE_EQ(dax, std::string("EVALUATE FILTER(T, T[k] IN {1, 2}) -- {1, 2}"));
	const std::string mdx =
		BuildChunkStatement("SELECT {} ON 0, {{chunk}} ON 1 FROM [Sales]", Mdx(), LiteralKind::TEXT, {"a"});
	REQUIRE_EQ(mdx, std::string("SELECT {} ON 0, {[Calendar].[Month Key].&[a]} ON 1 FROM [Sales]"));
}

TEST_CASE("DAX: the table expression is wrapped, and what surrounds it stays put") {
	const std::string plain = BuildChunkStatement("EVALUATE Shop", Dax(), LiteralKind::TEXT, {"a"});
	REQUIRE_EQ(plain, std::string("EVALUATE CALCULATETABLE(\nShop\n, 'Calendar'[Month Key] IN {\"a\"}\n)\n"));

	const std::string full = BuildChunkStatement(
		"DEFINE MEASURE Shop[m] = 1\nEVALUATE SUMMARIZECOLUMNS(Shop[City], \"m\", [m]) ORDER BY Shop[City] START AT \"B\";",
		Dax(), LiteralKind::NUMBER, {"7"});
	REQUIRE(Has(full, "DEFINE MEASURE Shop[m] = 1\nEVALUATE CALCULATETABLE(\nSUMMARIZECOLUMNS(Shop[City], \"m\", [m])\n, "
					  "'Calendar'[Month Key] IN {7}\n)\nORDER BY Shop[City] START AT \"B\";"));
}

TEST_CASE("DAX: keywords inside strings, names, comments and parentheses are not keywords") {
	const std::string s = BuildChunkStatement(
		"EVALUATE FILTER('order by'[evaluate], [Start] = \"EVALUATE x ORDER BY\") /* ORDER BY */ -- START AT\n", Dax(),
		LiteralKind::TEXT, {"a"});
	REQUIRE(Has(s, "CALCULATETABLE(\nFILTER('order by'[evaluate], [Start] = \"EVALUATE x ORDER BY\") /* ORDER BY */ "
				   "-- START AT\n, 'Calendar'[Month Key] IN {\"a\"}\n)"));
	const std::string nested =
		BuildChunkStatement("EVALUATE TOPN(3, Shop, Shop[City]) ORDER BY Shop[City]", Dax(), LiteralKind::TEXT, {"a"});
	REQUIRE(Has(nested, "\nTOPN(3, Shop, Shop[City])\n"));
	REQUIRE(Has(nested, ")\nORDER BY Shop[City]"));
}

TEST_CASE("DAX: a statement that cannot be wrapped is refused, and says what to do") {
	REQUIRE_THROWS_EXACTLY(ProtocolError,
						   BuildChunkStatement("EVALUATE A EVALUATE B", Dax(), LiteralKind::TEXT, {"a"}));
	REQUIRE_THROWS_EXACTLY(ProtocolError, BuildChunkStatement("DEFINE VAR x = 1", Dax(), LiteralKind::TEXT, {"a"}));
	try {
		BuildChunkStatement("EVALUATE A EVALUATE B", Dax(), LiteralKind::TEXT, {"a"});
		REQUIRE(false);
	} catch (const ProtocolError &e) {
		REQUIRE(Has(e.what(), "{{chunk}}"));
	}
}

TEST_CASE("MDX: the cube is replaced by a subselect") {
	const std::string set = "{[Calendar].[Month Key].&[a]}";
	REQUIRE_EQ(BuildChunkStatement("SELECT {[Measures].[Units]} ON 0 FROM [Sales]", Mdx(), LiteralKind::TEXT, {"a"}),
			   "SELECT {[Measures].[Units]} ON 0 FROM (SELECT " + set + " ON 0 FROM [Sales])");
	REQUIRE_EQ(BuildChunkStatement("WITH MEMBER [Measures].[x] AS 'from' SELECT {[Measures].[x]} ON 0 FROM /* from */ "
								   "[Sales] WHERE ([Shop].[City].&[Leeds])",
								   Mdx(), LiteralKind::TEXT, {"a"}),
			   "WITH MEMBER [Measures].[x] AS 'from' SELECT {[Measures].[x]} ON 0 FROM /* from */ (SELECT " + set +
				   " ON 0 FROM [Sales]) WHERE ([Shop].[City].&[Leeds])");
	REQUIRE_EQ(BuildChunkStatement("SELECT {} ON 0 FROM (SELECT {[Shop].[City].&[Leeds]} ON 0 FROM [Sales]) WHERE (x)",
								   Mdx(), LiteralKind::TEXT, {"a"}),
			   "SELECT {} ON 0 FROM (SELECT " + set +
				   " ON 0 FROM (SELECT {[Shop].[City].&[Leeds]} ON 0 FROM [Sales])) WHERE (x)");
	REQUIRE_EQ(BuildChunkStatement("SELECT {} ON 0 FROM Sales", Mdx(), LiteralKind::TEXT, {"a"}),
			   "SELECT {} ON 0 FROM (SELECT " + set + " ON 0 FROM Sales)");
	REQUIRE_THROWS_EXACTLY(ProtocolError, BuildChunkStatement("SELECT {} ON 0", Mdx(), LiteralKind::TEXT, {"a"}));
}

TEST_CASE("the column's language must be the statement's") {
	REQUIRE_THROWS_EXACTLY(ProtocolError, BuildChunkStatement("EVALUATE Shop", Mdx(), LiteralKind::TEXT, {"a"}));
	REQUIRE_THROWS_EXACTLY(ProtocolError,
						   BuildChunkStatement("SELECT {} ON 0 FROM [Sales]", Dax(), LiteralKind::TEXT, {"a"}));
	REQUIRE_THROWS_EXACTLY(ProtocolError, LanguageOf("UPDATE CUBE"));
	REQUIRE(LanguageOf("  -- note\n evaluate T") == Language::DAX);
	REQUIRE(LanguageOf("WITH SET x AS {} SELECT x ON 0 FROM [c]") == Language::MDX);
}

TEST_CASE("a chunk is described by its position and its first and last value") {
	REQUIRE_EQ(DescribeChunk(1, 9, {"202601"}), std::string("chunk 2 of 9 (202601)"));
	REQUIRE_EQ(DescribeChunk(0, 3, {"a", "b", "c"}), std::string("chunk 1 of 3 (a .. c)"));
}

TEST_CASE("discovery asks for the column's values") {
	REQUIRE_EQ(DiscoveryStatement(Dax()), std::string("EVALUATE VALUES('Calendar'[Month Key])"));
}
```

- [ ] **Step 4: Run the tests to see them fail**

Run the test command. Expected: it does not link, with `undefined reference to` errors naming `xmla::chunking::ParseChunkColumn`, `RenderValues`, `BuildChunkStatement` and the others.

- [ ] **Step 5: Write the implementation**

Create `src/xmla/chunking.cpp`:

```cpp
#include "xmla/chunking.hpp"

#include "xmla/errors.hpp"

#include <algorithm>
#include <cstdio>
#include <set>

namespace xmla {
namespace chunking {

namespace {

bool Space(char c) {
	return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

bool WordStart(char c) {
	return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_';
}

bool WordChar(char c) {
	return WordStart(c) || (c >= '0' && c <= '9');
}

std::string Upper(std::string s) {
	for (auto &c : s) {
		if (c >= 'a' && c <= 'z') {
			c = static_cast<char>(c - 'a' + 'A');
		}
	}
	return s;
}

std::string Trim(const std::string &s) {
	size_t b = 0;
	size_t e = s.size();
	while (b < e && Space(s[b])) {
		b++;
	}
	while (e > b && Space(s[e - 1])) {
		e--;
	}
	return s.substr(b, e - b);
}

//! Double every `quote` in `s`.
std::string Doubled(const std::string &s, char quote) {
	std::string out;
	for (char c : s) {
		out.push_back(c);
		if (c == quote) {
			out.push_back(c);
		}
	}
	return out;
}

//! If s[i] opens a comment, a string, a quoted name or a bracketed name, move i
//! past it and return true. An unterminated one runs to the end.
bool SkipOpaque(const std::string &s, size_t &i) {
	if (s.compare(i, 2, "//") == 0 || s.compare(i, 2, "--") == 0) {
		const size_t nl = s.find('\n', i);
		i = nl == std::string::npos ? s.size() : nl + 1;
		return true;
	}
	if (s.compare(i, 2, "/*") == 0) {
		const size_t close = s.find("*/", i + 2);
		i = close == std::string::npos ? s.size() : close + 2;
		return true;
	}
	const char c = s[i];
	if (c == '"' || c == '\'' || c == '[') {
		const char close = c == '[' ? ']' : c;
		i++;
		while (i < s.size()) {
			if (s[i] == close) {
				if (i + 1 < s.size() && s[i + 1] == close) {
					i += 2;
					continue;
				}
				i++;
				return true;
			}
			i++;
		}
		return true;
	}
	return false;
}

//! s[i] is '('. Move i past its matching ')'. False if there is none.
bool SkipParens(const std::string &s, size_t &i) {
	int depth = 0;
	while (i < s.size()) {
		if (SkipOpaque(s, i)) {
			continue;
		}
		if (s[i] == '(') {
			depth++;
		} else if (s[i] == ')') {
			depth--;
			if (depth == 0) {
				i++;
				return true;
			}
		}
		i++;
	}
	return false;
}

struct Word {
	size_t begin;
	size_t end;
	std::string upper;
};

//! Every bare word outside comments, strings, names and parentheses.
std::vector<Word> TopLevelWords(const std::string &s) {
	std::vector<Word> words;
	size_t i = 0;
	while (i < s.size()) {
		if (SkipOpaque(s, i)) {
			continue;
		}
		if (s[i] == '(') {
			if (!SkipParens(s, i)) {
				break;
			}
			continue;
		}
		if (WordStart(s[i])) {
			Word w;
			w.begin = i;
			while (i < s.size() && WordChar(s[i])) {
				i++;
			}
			w.end = i;
			w.upper = Upper(s.substr(w.begin, w.end - w.begin));
			words.push_back(w);
			continue;
		}
		i++;
	}
	return words;
}

void SkipTrivia(const std::string &s, size_t &i) {
	while (i < s.size()) {
		if (Space(s[i])) {
			i++;
			continue;
		}
		if (s.compare(i, 2, "//") == 0 || s.compare(i, 2, "--") == 0 || s.compare(i, 2, "/*") == 0) {
			SkipOpaque(s, i);
			continue;
		}
		return;
	}
}

const char *const kUsePlaceholder = "; write {{chunk}} in the statement where the values belong";

std::string WrapDax(const std::string &s, const std::string &filter) {
	const std::vector<Word> words = TopLevelWords(s);
	size_t evaluates = 0;
	size_t begin = 0;
	size_t end = s.size();
	for (const auto &w : words) {
		if (w.upper == "EVALUATE") {
			evaluates++;
			begin = w.end;
		} else if (evaluates == 1 && end == s.size() && (w.upper == "ORDER" || w.upper == "START")) {
			end = w.begin;
		}
	}
	if (evaluates != 1) {
		throw ProtocolError(std::string("a chunked DAX statement needs exactly one EVALUATE") + kUsePlaceholder);
	}
	// A trailing separator belongs after the wrapper, not inside it.
	size_t expr_end = end;
	while (expr_end > begin && (Space(s[expr_end - 1]) || s[expr_end - 1] == ';')) {
		expr_end--;
	}
	const std::string expression = Trim(s.substr(begin, expr_end - begin));
	if (expression.empty()) {
		throw ProtocolError(std::string("found no table expression after EVALUATE") + kUsePlaceholder);
	}
	// Each part on its own line, so a line comment that ends the expression
	// cannot swallow the filter.
	return s.substr(0, begin) + " CALCULATETABLE(\n" + expression + "\n, " + filter + "\n)\n" + s.substr(end);
}

std::string WrapMdx(const std::string &s, const std::string &set) {
	const std::vector<Word> words = TopLevelWords(s);
	for (const auto &w : words) {
		if (w.upper != "FROM") {
			continue;
		}
		size_t begin = w.end;
		SkipTrivia(s, begin);
		size_t end = begin;
		if (begin < s.size() && s[begin] == '(') {
			if (!SkipParens(s, end)) {
				break;
			}
		} else if (begin < s.size() && s[begin] == '[') {
			SkipOpaque(s, end);
		} else if (begin < s.size() && WordStart(s[begin])) {
			while (end < s.size() && WordChar(s[end])) {
				end++;
			}
		} else {
			break;
		}
		return s.substr(0, begin) + "(SELECT " + set + " ON 0 FROM " + s.substr(begin, end - begin) + ")" +
			   s.substr(end);
	}
	throw ProtocolError(std::string("found no FROM <cube> to restrict in the MDX statement") + kUsePlaceholder);
}

bool LooksNumeric(const std::string &v) {
	if (v.empty()) {
		return false;
	}
	bool digit = false;
	for (char c : v) {
		if (c >= '0' && c <= '9') {
			digit = true;
		} else if (c != '+' && c != '-' && c != '.' && c != 'e' && c != 'E') {
			return false;
		}
	}
	return digit;
}

struct DateParts {
	int year = 0, month = 0, day = 0, hour = 0, minute = 0, second = 0;
};

DateParts ParseDate(const std::string &v) {
	DateParts d;
	char sep = 0;
	const int n = std::sscanf(v.c_str(), "%4d-%2d-%2d%c%2d:%2d:%2d", &d.year, &d.month, &d.day, &sep, &d.hour,
							  &d.minute, &d.second);
	const bool date_only = n == 3;
	const bool date_time = n == 7 && (sep == ' ' || sep == 'T');
	if ((!date_only && !date_time) || d.month < 1 || d.month > 12 || d.day < 1 || d.day > 31 || d.hour > 23 ||
		d.minute > 59 || d.second > 59 || d.hour < 0 || d.minute < 0 || d.second < 0) {
		throw ProtocolError("chunk value '" + v + "' is not a date (YYYY-MM-DD or YYYY-MM-DD hh:mm:ss)");
	}
	return d;
}

std::string DaxLiteral(LiteralKind kind, const std::string &v) {
	if (kind == LiteralKind::TEXT) {
		return "\"" + Doubled(v, '"') + "\"";
	}
	if (kind == LiteralKind::NUMBER) {
		if (!LooksNumeric(v)) {
			throw ProtocolError("chunk value '" + v + "' is not a number");
		}
		return v;
	}
	const DateParts d = ParseDate(v);
	char buf[96];
	std::snprintf(buf, sizeof(buf), "(DATE(%d, %d, %d) + TIME(%d, %d, %d))", d.year, d.month, d.day, d.hour, d.minute,
				  d.second);
	return buf;
}

std::string MdxKey(LiteralKind kind, const std::string &v) {
	if (kind == LiteralKind::NUMBER && !LooksNumeric(v)) {
		throw ProtocolError("chunk value '" + v + "' is not a number");
	}
	if (kind == LiteralKind::DATE) {
		const DateParts d = ParseDate(v);
		char buf[64];
		std::snprintf(buf, sizeof(buf), "%04d-%02d-%02dT%02d:%02d:%02d", d.year, d.month, d.day, d.hour, d.minute,
					  d.second);
		return buf;
	}
	return Doubled(v, ']');
}

//! Read `[name]` at s[i], with `]]` as a literal `]`. False if not one.
bool ReadBracketed(const std::string &s, size_t &i, std::string &out) {
	if (i >= s.size() || s[i] != '[') {
		return false;
	}
	out.clear();
	i++;
	while (i < s.size()) {
		if (s[i] == ']') {
			if (i + 1 < s.size() && s[i + 1] == ']') {
				out.push_back(']');
				i += 2;
				continue;
			}
			i++;
			return !out.empty();
		}
		out.push_back(s[i++]);
	}
	return false;
}

}  // namespace

std::string ChunkColumn::Reference() const {
	if (language == Language::DAX) {
		return "'" + Doubled(table, '\'') + "'[" + Doubled(column, ']') + "]";
	}
	return "[" + Doubled(table, ']') + "].[" + Doubled(column, ']') + "]";
}

Language LanguageOf(const std::string &statement) {
	size_t i = 0;
	SkipTrivia(statement, i);
	size_t end = i;
	while (end < statement.size() && WordChar(statement[end])) {
		end++;
	}
	const std::string keyword = Upper(statement.substr(i, end - i));
	if (keyword == "EVALUATE" || keyword == "DEFINE" || keyword == "VAR") {
		return Language::DAX;
	}
	if (keyword == "SELECT" || keyword == "WITH") {
		return Language::MDX;
	}
	throw ProtocolError("a chunked statement must begin with EVALUATE, DEFINE, VAR, SELECT or WITH");
}

ChunkColumn ParseChunkColumn(const std::string &text) {
	const std::string s = Trim(text);
	ChunkColumn out;
	size_t i = 0;
	if (!s.empty() && s[0] == '[') {
		// [Dimension].[Hierarchy]
		out.language = Language::MDX;
		if (ReadBracketed(s, i, out.table) && i < s.size() && s[i] == '.' && ReadBracketed(s, ++i, out.column) &&
			i == s.size()) {
			return out;
		}
	} else if (!s.empty()) {
		// 'Table'[Column] or Table[Column]
		out.language = Language::DAX;
		bool table_ok = false;
		if (s[0] == '\'') {
			i = 1;
			while (i < s.size()) {
				if (s[i] == '\'') {
					if (i + 1 < s.size() && s[i + 1] == '\'') {
						out.table.push_back('\'');
						i += 2;
						continue;
					}
					i++;
					table_ok = !out.table.empty();
					break;
				}
				out.table.push_back(s[i++]);
			}
		} else {
			while (i < s.size() && WordChar(s[i])) {
				out.table.push_back(s[i++]);
			}
			table_ok = !out.table.empty();
		}
		if (table_ok && ReadBracketed(s, i, out.column) && i == s.size()) {
			return out;
		}
	}
	throw ProtocolError("chunk_column must be 'Table'[Column] for DAX or [Dimension].[Hierarchy] for MDX, not: " +
						text);
}

std::string RenderValues(const ChunkColumn &column, LiteralKind kind, const std::vector<std::string> &values) {
	std::string out = "{";
	for (size_t i = 0; i < values.size(); i++) {
		if (i > 0) {
			out += ", ";
		}
		if (column.language == Language::DAX) {
			out += DaxLiteral(kind, values[i]);
		} else {
			out += column.Reference() + ".&[" + MdxKey(kind, values[i]) + "]";
		}
	}
	return out + "}";
}

std::vector<std::vector<std::string>> GroupValues(const std::vector<std::string> &values, size_t size) {
	std::vector<std::vector<std::string>> groups;
	if (size == 0) {
		size = 1;
	}
	for (size_t i = 0; i < values.size(); i += size) {
		const size_t end = std::min(values.size(), i + size);
		groups.emplace_back(values.begin() + static_cast<std::ptrdiff_t>(i),
							values.begin() + static_cast<std::ptrdiff_t>(end));
	}
	return groups;
}

std::vector<std::string> SortAndBound(const std::vector<std::string> &values, const std::string &from,
									  const std::string &to) {
	std::set<std::string> sorted;
	for (const auto &v : values) {
		if (v.empty() || (!from.empty() && v < from) || (!to.empty() && v > to)) {
			continue;
		}
		sorted.insert(v);
	}
	return std::vector<std::string>(sorted.begin(), sorted.end());
}

std::string BuildChunkStatement(const std::string &statement, const ChunkColumn &column, LiteralKind kind,
								const std::vector<std::string> &values) {
	if (LanguageOf(statement) != column.language) {
		throw ProtocolError(column.language == Language::DAX
								? "chunk_column is a DAX column but the statement is MDX; use [Dimension].[Hierarchy]"
								: "chunk_column is an MDX hierarchy but the statement is DAX; use 'Table'[Column]");
	}
	const std::string rendered = RenderValues(column, kind, values);
	static const std::string kPlaceholder = "{{chunk}}";
	if (statement.find(kPlaceholder) != std::string::npos) {
		std::string out;
		size_t at = 0;
		for (;;) {
			const size_t hit = statement.find(kPlaceholder, at);
			if (hit == std::string::npos) {
				out += statement.substr(at);
				return out;
			}
			out += statement.substr(at, hit - at);
			out += rendered;
			at = hit + kPlaceholder.size();
		}
	}
	if (column.language == Language::DAX) {
		return WrapDax(statement, column.Reference() + " IN " + rendered);
	}
	return WrapMdx(statement, rendered);
}

std::string DiscoveryStatement(const ChunkColumn &column) {
	return "EVALUATE VALUES(" + column.Reference() + ")";
}

std::string DescribeChunk(size_t index, size_t total, const std::vector<std::string> &values) {
	std::string out = "chunk " + std::to_string(index + 1) + " of " + std::to_string(total) + " (";
	if (!values.empty()) {
		out += values.front();
		if (values.size() > 1) {
			out += " .. " + values.back();
		}
	}
	return out + ")";
}

}  // namespace chunking
}  // namespace xmla
```

Notes on what the code does, for review:

- `TopLevelWords` is what makes the wrappers safe. It returns bare words that are outside comments, strings, quoted and bracketed names, and parentheses, so an `ORDER BY` inside a string or a `FROM` inside a subselect is never taken for the statement's own.
- The DAX wrapper puts the expression, the filter and the closing parenthesis on separate lines, so a `--` comment at the end of the user's expression cannot comment out the filter.
- A `NUMBER` value is only accepted if it is made of digits, sign, point and exponent, and a `DATE` only if it parses. Text is quoted with its quote character doubled. Together with `ParseChunkColumn` this is what stops a value or column name carrying query text.

- [ ] **Step 6: Add the file to the extension build**

In `CMakeLists.txt`, find the line `    src/xmla/rowset.cpp` in the extension's source list and add a line directly above it:

```cmake
    src/xmla/chunking.cpp
```

- [ ] **Step 7: Run the tests to see them pass**

Run the test command. Expected last line: `164 case(s), 0 failed` (152 existing plus 12).

- [ ] **Step 8: Commit**

```bash
git add src/include/xmla/chunking.hpp src/xmla/chunking.cpp test/cpp/test_chunking.cpp CMakeLists.txt
git commit -m "Add chunk column parsing, value literals and statement wrapping"
```

---

### Task 2: Joining the rows of several responses

**Files:**
- Modify: `src/include/xmla/rowset.hpp`
- Modify: `src/xmla/rowset.cpp`
- Test: `test/cpp/test_chunking.cpp`

- [ ] **Step 1: Write the failing test**

Append to `test/cpp/test_chunking.cpp`:

```cpp
// ---- rowsets from several chunks ----

static std::string Doc(const std::string &rows) {
	return "<Envelope><Body><ExecuteResponse><return>"
		   "<root xmlns=\"urn:schemas-microsoft-com:xml-analysis:rowset\" "
		   "xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\"><Session SessionId=\"SID-1\"/>" +
		   rows + "</root></return></ExecuteResponse></Body></Envelope>";
}

TEST_CASE("rowsets append by column name, and a type widens across them") {
	Rowset a = ParseRowset(Doc("<row><City>Leeds</City><Units xsi:type=\"xsd:int\">4</Units></row>"));
	Rowset b = ParseRowset(Doc("<row><Units xsi:type=\"xsd:double\">2.5</Units><Extra>x</Extra><City>York</City></row>"
							   "<row><City>Hull</City></row>"));
	AppendRowset(a, std::move(b));
	REQUIRE_EQ(a.size(), 3u);
	REQUIRE(a.columns == std::vector<std::string>({"City", "Units", "Extra"}));
	REQUIRE_EQ(a.column_types[1], std::string("double"));
	REQUIRE_EQ(a.Row(1).At("City"), std::string("York"));
	REQUIRE_EQ(a.Row(1).At("Units"), std::string("2.5"));
	REQUIRE_EQ(a.Row(1).At("Extra"), std::string("x"));
	REQUIRE_EQ(a.Row(2).At("City"), std::string("Hull"));
	REQUIRE(!a.Row(0).Has("Extra"));

	Rowset empty;
	AppendRowset(empty, ParseRowset(Doc("<row><City>Leeds</City></row>")));
	REQUIRE_EQ(empty.size(), 1u);
	REQUIRE_EQ(empty.columns.size(), 1u);
}
```

- [ ] **Step 2: Run the tests to see them fail**

Run the test command. Expected: a compile error, `'AppendRowset' was not declared in this scope`.

- [ ] **Step 3: Declare it**

Apply to `src/include/xmla/rowset.hpp` (the declaration goes directly above `DescribeResponseShape`):

```diff
--- a/src/include/xmla/rowset.hpp
+++ b/src/include/xmla/rowset.hpp
@@ -286,6 +286,11 @@
 //! default `...:rowset` namespace needs no special handling.
 Rowset ParseRowset(const std::string &text);
 
+//! Add the rows of `from` to `into`. Columns are matched by name; one `into`
+//! does not have is appended. Where both give a column a type and they differ,
+//! the type widens as it does between cells of one response.
+void AppendRowset(Rowset &into, Rowset &&from);
+
 //! What a response looks like, with no value in it: everything before the first
 //! <row> (the envelope and any schema block), then that row's tags - names and
 //! attributes - with their text removed. For diagnostics; see XMLA_DEBUG_SHAPE.
```

- [ ] **Step 4: Define it**

Apply to `src/xmla/rowset.cpp`. The function goes directly after `ParseRowset`, before the unnamed namespace that holds `SplitBracketed`. It uses `Widen`, which is already defined earlier in the file.

```diff
--- a/src/xmla/rowset.cpp
+++ b/src/xmla/rowset.cpp
@@ -677,6 +677,38 @@
 	return out;
 }
 
+void AppendRowset(Rowset &into, Rowset &&from) {
+	if (into.cells.size() + from.cells.size() > UINT32_MAX) {
+		throw ProtocolError("rowset exceeds the addressable number of cells");
+	}
+	into.column_types.resize(into.columns.size());
+	std::vector<uint32_t> mapping(from.columns.size());
+	for (size_t i = 0; i < from.columns.size(); i++) {
+		size_t at = into.ColumnIndex(from.columns[i]);
+		if (at == Rowset::NO_COLUMN) {
+			at = into.columns.size();
+			into.columns.push_back(from.columns[i]);
+			into.column_types.push_back(std::string());
+		}
+		mapping[i] = static_cast<uint32_t>(at);
+		const std::string type = i < from.column_types.size() ? from.column_types[i] : std::string();
+		std::string &mine = into.column_types[at];
+		if (mine.empty()) {
+			mine = type;
+		} else if (!type.empty()) {
+			mine = Widen(mine, type);
+		}
+	}
+	const uint32_t base = static_cast<uint32_t>(into.cells.size());
+	for (auto &cell : from.cells) {
+		cell.column = mapping[cell.column];
+		into.cells.push_back(std::move(cell));
+	}
+	for (size_t r = 1; r < from.row_starts.size(); r++) {
+		into.row_starts.push_back(base + from.row_starts[r]);
+	}
+}
+
 namespace {
 
 //! Split `[a].[b].[c]` into a, b, c. A `]]` inside brackets is a literal `]`.
```

- [ ] **Step 5: Run the tests to see them pass**

Run the test command. Expected last line: `165 case(s), 0 failed`.

- [ ] **Step 6: Commit**

```bash
git add src/include/xmla/rowset.hpp src/xmla/rowset.cpp test/cpp/test_chunking.cpp
git commit -m "Add AppendRowset to join the rows of several responses"
```

---

### Task 3: The chunk loop

Runs the chunks on one session, retries a dropped connection once, and puts the chunk in front of any error.

**Files:**
- Modify: `src/xmla/chunking.cpp`
- Test: `test/cpp/test_chunking.cpp`

- [ ] **Step 1: Write the failing tests**

Append to `test/cpp/test_chunking.cpp`:

```cpp
// ---- the chunk loop against a scripted server ----

static const char *kAuth =
	"<Envelope><Body><AuthenticateResponse "
	"xmlns=\"http://schemas.microsoft.com/analysisservices/2003/ext\">"
	"<SspiHandshake>AQID</SspiHandshake></AuthenticateResponse></Body></Envelope>";

static ConnectionTarget Target() {
	ConnectionTarget t;
	t.host = "instance.invalid";
	t.port = 2383;
	return t;
}

//! A session whose server answers each Execute with the next of `responses`.
static std::unique_ptr<Session> Scripted(const std::vector<std::string> &responses) {
	auto chan = std::make_shared<BytesChannel>();
	chan->Queue(PlainResponseWire(kAuth, 0));
	FakeSealProvider server_side(16, 2888);
	for (const auto &r : responses) {
		chan->Queue(SealedResponseWire(server_side, r, 0));
	}
	std::unique_ptr<Session> session(new Session(Target(), Credential()));
	session->Open(chan, std::unique_ptr<GssContext>(new FakeGssContext(1, 16, 2888)));
	return session;
}

static const char *kFault = "<Envelope><Body><Fault><faultcode>XMLAnalysisError</faultcode>"
							"<faultstring>The operation was cancelled.</faultstring></Fault></Body></Envelope>";

TEST_CASE("chunks run in order on one session and their rows are combined") {
	auto session = Scripted({Doc("<row><City>Leeds</City></row>"), Doc(""), Doc("<row><City>York</City></row>")});
	int before = 0;
	ChunkRun run;
	run.before_chunk = [&before]() { before++; };
	const Rowset rs = ExecuteChunked(session, "EVALUATE Shop", "", Dax(), LiteralKind::TEXT,
									 GroupValues({"a", "b", "c"}, 1), run);
	REQUIRE_EQ(rs.size(), 2u);
	REQUIRE_EQ(rs.Row(0).At("City"), std::string("Leeds"));
	REQUIRE_EQ(rs.Row(1).At("City"), std::string("York"));
	REQUIRE_EQ(before, 3);
}

TEST_CASE("a server error on a chunk fails the run, names the chunk, and is not retried") {
	auto session = Scripted({Doc("<row><City>Leeds</City></row>"), kFault});
	int reopened = 0;
	ChunkRun run;
	run.reopen = [&reopened]() {
		reopened++;
		return Scripted({});
	};
	try {
		ExecuteChunked(session, "EVALUATE Shop", "", Dax(), LiteralKind::TEXT, GroupValues({"202601", "202602"}, 1),
					   run);
		REQUIRE(false);
	} catch (const ServerError &e) {
		REQUIRE(Has(e.what(), "chunk 2 of 2 (202602) failed after "));
		REQUIRE(Has(e.what(), "The operation was cancelled."));
	}
	REQUIRE_EQ(reopened, 0);
}

TEST_CASE("a dropped connection is retried once on a new session") {
	// The first server answers chunk 1 and then goes away.
	auto session = Scripted({Doc("<row><City>Leeds</City></row>")});
	int reopened = 0;
	ChunkRun run;
	run.reopen = [&reopened]() {
		reopened++;
		return Scripted({Doc("<row><City>York</City></row>")});
	};
	const Rowset rs =
		ExecuteChunked(session, "EVALUATE Shop", "", Dax(), LiteralKind::TEXT, GroupValues({"a", "b"}, 1), run);
	REQUIRE_EQ(rs.size(), 2u);
	REQUIRE_EQ(rs.Row(1).At("City"), std::string("York"));
	REQUIRE_EQ(reopened, 1);
}

TEST_CASE("a second dropped connection on the same chunk fails the run") {
	auto session = Scripted({});
	int reopened = 0;
	ChunkRun run;
	run.reopen = [&reopened]() {
		reopened++;
		return Scripted({});
	};
	try {
		ExecuteChunked(session, "EVALUATE Shop", "", Dax(), LiteralKind::TEXT, GroupValues({"a"}, 1), run);
		REQUIRE(false);
	} catch (const ConnectionError &e) {
		REQUIRE(Has(e.what(), "chunk 1 of 1 (a) failed after "));
	}
	REQUIRE_EQ(reopened, 1);
}

TEST_CASE("before_chunk can cancel the run") {
	auto session = Scripted({Doc("<row><City>Leeds</City></row>")});
	ChunkRun run;
	int calls = 0;
	run.before_chunk = [&calls]() {
		if (++calls == 2) {
			throw std::runtime_error("cancelled");
		}
	};
	bool cancelled = false;
	try {
		ExecuteChunked(session, "EVALUATE Shop", "", Dax(), LiteralKind::TEXT, GroupValues({"a", "b"}, 1), run);
	} catch (const std::runtime_error &e) {
		cancelled = std::string(e.what()) == "cancelled";
	}
	REQUIRE(cancelled);
}
```

How these work: `Scripted` builds a real `Session` over a `BytesChannel` that holds a canned login reply followed by one sealed response per expected query. When the canned responses run out, the next read fails with `ConnectionError`, which is how the tests stand in for a dropped connection.

- [ ] **Step 2: Run the tests to see them fail**

Run the test command. Expected: it does not link, `undefined reference to xmla::chunking::ExecuteChunked`.

- [ ] **Step 3: Add the error helper**

In `src/xmla/chunking.cpp`, add `#include <chrono>` after `#include <algorithm>`. Then, inside the unnamed namespace, directly before its closing `}  // namespace` line (the one followed by `std::string ChunkColumn::Reference`), add:

```cpp
//! Rethrow `error` as the same class with `prefix` in front of its message.
[[noreturn]] void RethrowWithPrefix(const XmlaError &error, const std::string &prefix) {
	const std::string message = prefix + ": " + error.message();
	if (dynamic_cast<const AuthorizationError *>(&error)) {
		throw AuthorizationError(message, error.detail());
	}
	if (dynamic_cast<const AuthenticationError *>(&error)) {
		throw AuthenticationError(message, error.detail());
	}
	if (dynamic_cast<const ServerError *>(&error)) {
		throw ServerError(message, error.detail());
	}
	if (dynamic_cast<const ConnectionError *>(&error)) {
		throw ConnectionError(message, error.detail());
	}
	if (dynamic_cast<const NegotiationError *>(&error)) {
		throw NegotiationError(message, error.detail());
	}
	if (dynamic_cast<const ProtocolError *>(&error)) {
		throw ProtocolError(message, error.detail());
	}
	throw XmlaError(message, error.detail());
}
```

- [ ] **Step 4: Add the loop**

In the same file, directly before the final `}  // namespace chunking` line, add:

```cpp
Rowset ExecuteChunked(std::unique_ptr<Session> &session, const std::string &statement, const std::string &catalog,
					  const ChunkColumn &column, LiteralKind kind,
					  const std::vector<std::vector<std::string>> &groups, const ChunkRun &run) {
	Rowset all;
	for (size_t i = 0; i < groups.size(); i++) {
		if (run.before_chunk) {
			run.before_chunk();
		}
		const std::string query = BuildChunkStatement(statement, column, kind, groups[i]);
		bool retried = false;
		for (;;) {
			const auto started = std::chrono::steady_clock::now();
			try {
				AppendRowset(all, session->Execute(query, catalog));
				break;
			} catch (const XmlaError &error) {
				const double seconds =
					std::chrono::duration<double>(std::chrono::steady_clock::now() - started).count();
				const bool dropped = dynamic_cast<const ConnectionError *>(&error) != nullptr;
				const bool timed_out = run.no_retry_after_seconds > 0 && seconds >= run.no_retry_after_seconds;
				if (dropped && !retried && !timed_out && run.reopen) {
					retried = true;
					session = run.reopen();
					continue;
				}
				char took[48];
				std::snprintf(took, sizeof(took), " failed after %.0f s", seconds);
				RethrowWithPrefix(error, DescribeChunk(i, groups.size(), groups[i]) + took);
			}
		}
	}
	return all;
}
```

- [ ] **Step 5: Run the tests to see them pass**

Run the test command. Expected last line: `170 case(s), 0 failed`.

- [ ] **Step 6: Commit**

```bash
git add src/xmla/chunking.cpp test/cpp/test_chunking.cpp
git commit -m "Add ExecuteChunked: run a statement as several queries on one session"
```

---

### Task 4: The `xmla_execute` arguments

**Files:**
- Modify: `src/xmla_functions.cpp`
- Modify: `test/sql/xmla_surface.test`

This file cannot be unit-tested here. It is syntax-checked against DuckDB's headers in this task and run for real in Task 6.

- [ ] **Step 1: Apply the change**

Apply to `src/xmla_functions.cpp`:

```diff
--- a/src/xmla_functions.cpp
+++ b/src/xmla_functions.cpp
@@ -3,6 +3,7 @@
 #include "duckdb/common/exception/conversion_exception.hpp"
 #include "duckdb/common/vector_operations/vector_operations.hpp"
 #include "duckdb/main/extension/extension_loader.hpp"
+#include "xmla/chunking.hpp"
 #include "xmla/envelopes.hpp"
 #include "xmla/errors.hpp"
 #include "xmla_connection.hpp"
@@ -73,6 +74,147 @@
 	return shape;
 }
 
+//! The chunk arguments of one xmla_execute call.
+struct XmlaChunking {
+	bool enabled = false;
+	xmla::chunking::ChunkColumn column;
+	//! True when the caller gave chunk_values; false means discover them.
+	bool has_values = false;
+	std::vector<std::string> values;
+	xmla::chunking::LiteralKind kind = xmla::chunking::LiteralKind::TEXT;
+	std::string from;
+	std::string to;
+	idx_t size = 1;
+};
+
+//! How a value of this SQL type is written into a query.
+xmla::chunking::LiteralKind KindForType(const LogicalType &type) {
+	if (type.IsNumeric()) {
+		return xmla::chunking::LiteralKind::NUMBER;
+	}
+	switch (type.id()) {
+	case LogicalTypeId::DATE:
+	case LogicalTypeId::TIMESTAMP:
+	case LogicalTypeId::TIMESTAMP_SEC:
+	case LogicalTypeId::TIMESTAMP_MS:
+	case LogicalTypeId::TIMESTAMP_NS:
+		return xmla::chunking::LiteralKind::DATE;
+	default:
+		return xmla::chunking::LiteralKind::TEXT;
+	}
+}
+
+//! How a value of this server type is written into a query.
+xmla::chunking::LiteralKind KindForXsd(const std::string &xsd) {
+	if (xsd == "dateTime" || xsd == "date") {
+		return xmla::chunking::LiteralKind::DATE;
+	}
+	static const char *const kNumbers[] = {"byte", "short", "int", "long", "integer", "unsignedByte",
+										   "unsignedShort", "unsignedInt", "unsignedLong", "double", "float",
+										   "decimal"};
+	for (const auto *number : kNumbers) {
+		if (xsd == number) {
+			return xmla::chunking::LiteralKind::NUMBER;
+		}
+	}
+	return xmla::chunking::LiteralKind::TEXT;
+}
+
+XmlaChunking ChunkingFrom(TableFunctionBindInput &input) {
+	XmlaChunking chunking;
+	bool any_other = false;
+	for (const auto &named : input.named_parameters) {
+		if (named.second.IsNull()) {
+			continue;
+		}
+		const auto key = StringUtil::Lower(named.first.GetIdentifierName());
+		if (key == "chunk_column") {
+			chunking.enabled = true;
+			try {
+				chunking.column = xmla::chunking::ParseChunkColumn(StringValue::Get(named.second));
+			} catch (const xmla::XmlaError &error) {
+				throw BinderException("xmla: %s", error.what());
+			}
+		} else if (key == "chunk_values") {
+			any_other = true;
+			if (named.second.type().id() != LogicalTypeId::LIST) {
+				throw BinderException("xmla: chunk_values must be a list, such as ['202601', '202602']");
+			}
+			chunking.has_values = true;
+			chunking.kind = KindForType(ListType::GetChildType(named.second.type()));
+			for (const auto &child : ListValue::GetChildren(named.second)) {
+				if (child.IsNull()) {
+					throw BinderException("xmla: chunk_values must not contain NULL");
+				}
+				chunking.values.push_back(child.ToString());
+			}
+			if (chunking.values.empty()) {
+				throw BinderException("xmla: chunk_values is empty; leave it out to discover the values");
+			}
+		} else if (key == "chunk_from") {
+			any_other = true;
+			chunking.from = StringValue::Get(named.second);
+		} else if (key == "chunk_to") {
+			any_other = true;
+			chunking.to = StringValue::Get(named.second);
+		} else if (key == "chunk_size") {
+			any_other = true;
+			const auto size = named.second.GetValue<int64_t>();
+			if (size < 1) {
+				throw BinderException("xmla: chunk_size must be 1 or more");
+			}
+			chunking.size = NumericCast<idx_t>(size);
+		}
+	}
+	if (!chunking.enabled && any_other) {
+		throw BinderException("xmla: chunk_values, chunk_from, chunk_to and chunk_size need chunk_column");
+	}
+	if (chunking.has_values && (!chunking.from.empty() || !chunking.to.empty())) {
+		throw BinderException("xmla: chunk_from and chunk_to apply to discovered values; with chunk_values, "
+							  "list only the values you want");
+	}
+	return chunking;
+}
+
+//! The values to chunk on when the caller gave none: every value the column
+//! has, within the bounds. Sets chunking.values and chunking.kind.
+void DiscoverChunkValues(xmla::Session &session, const std::string &catalog, XmlaChunking &chunking) {
+	std::vector<std::string> found;
+	if (chunking.column.language == xmla::chunking::Language::DAX) {
+		const auto rowset = session.Execute(xmla::chunking::DiscoveryStatement(chunking.column), catalog);
+		chunking.kind = rowset.column_types.empty() ? xmla::chunking::LiteralKind::TEXT
+													: KindForXsd(rowset.column_types[0]);
+		for (const auto &cell : rowset.cells) {
+			if (cell.column == 0) {
+				std::string value = cell.value;
+				if (chunking.kind == xmla::chunking::LiteralKind::DATE && value.size() > 10 && value[10] == 'T') {
+					value[10] = ' ';
+				}
+				found.push_back(value);
+			}
+		}
+	} else {
+		std::map<std::string, std::string> restrictions;
+		restrictions["HIERARCHY_UNIQUE_NAME"] = chunking.column.Reference();
+		const auto rowset = session.Discover("MDSCHEMA_MEMBERS", restrictions, catalog);
+		chunking.kind = xmla::chunking::LiteralKind::TEXT;
+		for (idx_t i = 0; i < rowset.size(); i++) {
+			const auto row = rowset.Row(i);
+			const auto *type = row.Find("MEMBER_TYPE");
+			const auto *member_key = row.Find("MEMBER_KEY");
+			// MEMBER_TYPE 1 is a regular member; 2 is the All member.
+			if (type && *type == "1" && member_key) {
+				found.push_back(*member_key);
+			}
+		}
+	}
+	chunking.values = xmla::chunking::SortAndBound(found, chunking.from, chunking.to);
+	if (chunking.values.empty()) {
+		throw InvalidInputException("xmla: found no values of %s between '%s' and '%s' to chunk on",
+									chunking.column.Reference(), chunking.from, chunking.to);
+	}
+}
+
 //! The DuckDB type for an XSD type name as the server reports it. Anything not
 //! listed - including "no type given" - stays text.
 LogicalType TypeForXsd(const std::string &xsd) {
@@ -225,6 +367,7 @@
 	auto params = ParamsFrom(input);
 	const auto shape = ShapeFrom(input);
 	const auto statement = StringValue::Get(input.inputs[1]);
+	auto chunking = ChunkingFrom(input);
 
 	// The read-only guard runs BEFORE any connection is opened.
 	//
@@ -237,6 +380,10 @@
 	// the query, not an I/O outcome.
 	try {
 		xmla::envelopes::RejectIfMutating(statement);
+		if (chunking.enabled && xmla::chunking::LanguageOf(statement) != chunking.column.language) {
+			// BuildChunkStatement would say the same after connecting; say it now.
+			xmla::chunking::BuildChunkStatement(statement, chunking.column, chunking.kind, {});
+		}
 	} catch (const xmla::XmlaError &error) {
 		throw BinderException("xmla: %s", error.what());
 	}
@@ -248,7 +395,20 @@
 		// guard belongs with the envelope, and this layer must not be the only
 		// thing standing between a caller and a writeback. Neither check is
 		// sufficient on its own: grant the account read-only permissions.
-		result->rowset = session->Execute(statement, params.catalog);
+		if (!chunking.enabled) {
+			result->rowset = session->Execute(statement, params.catalog);
+		} else {
+			if (!chunking.has_values) {
+				DiscoverChunkValues(*session, params.catalog, chunking);
+			}
+			xmla::chunking::ChunkRun run;
+			run.reopen = [&context, &params]() { return OpenSession(context, params); };
+			run.before_chunk = [&context]() { context.InterruptCheck(); };
+			run.no_retry_after_seconds = params.timeout_seconds;
+			result->rowset = xmla::chunking::ExecuteChunked(
+				session, statement, params.catalog, chunking.column, chunking.kind,
+				xmla::chunking::GroupValues(chunking.values, chunking.size), run);
+		}
 		session->Close();
 	} catch (const xmla::XmlaError &error) {
 		RethrowXmlaError(error);
@@ -381,7 +541,12 @@
 		.AddKeywordOnly("catalog", LogicalType::VARCHAR, Value(LogicalType::VARCHAR))
 		.AddKeywordOnly("secret", LogicalType::VARCHAR, Value(LogicalType::VARCHAR))
 		.AddKeywordOnly("types", LogicalType::VARCHAR, Value(LogicalType::VARCHAR))
-		.AddKeywordOnly("names", LogicalType::VARCHAR, Value(LogicalType::VARCHAR));
+		.AddKeywordOnly("names", LogicalType::VARCHAR, Value(LogicalType::VARCHAR))
+		.AddKeywordOnly("chunk_column", LogicalType::VARCHAR, Value(LogicalType::VARCHAR))
+		.AddKeywordOnly("chunk_values", LogicalType::ANY, Value(LogicalType::SQLNULL))
+		.AddKeywordOnly("chunk_from", LogicalType::VARCHAR, Value(LogicalType::VARCHAR))
+		.AddKeywordOnly("chunk_to", LogicalType::VARCHAR, Value(LogicalType::VARCHAR))
+		.AddKeywordOnly("chunk_size", LogicalType::BIGINT, Value(LogicalType::BIGINT));
 	loader.RegisterFunction(execute);
 }
 
```

What it adds:

- `XmlaChunking` and `ChunkingFrom` read the five arguments and reject misuse at bind, before any connection: a non-list or empty or NULL-holding `chunk_values`, `chunk_size` under 1, any chunk argument without `chunk_column`, and bounds together with an explicit list.
- `KindForType` decides how explicit values are written from the SQL type of the list; `KindForXsd` does the same for discovered values from the type the server reports.
- `DiscoverChunkValues` asks for the values when none were given: a DAX `VALUES` query, or the `MDSCHEMA_MEMBERS` rowset for an MDX hierarchy, keeping regular members only. Finding none is an error.
- `ExecuteBind` checks the statement's language against the column's before connecting, then either runs the statement as before or hands it to `ExecuteChunked` with a reconnect function, DuckDB's interrupt check, and the connection's timeout as the point past which a failure is not retried.
- `chunk_values` is registered as type `ANY` with a NULL default so that a list of any element type is accepted.

- [ ] **Step 2: Syntax-check against DuckDB**

```bash
cd /home/user/xmla-extension && g++ -std=c++17 -fsyntax-only -Wall -Isrc/include -Iduckdb/src/include src/xmla_functions.cpp 2>&1 | grep -v "^In file\|note:"
```

Expected: no output. If `duckdb/src/include` is empty, run `git submodule update --init --depth 1 && git -C duckdb fetch --depth 1 origin tag v2.0.1 && git -C duckdb checkout -q v2.0.1` first.

- [ ] **Step 3: Add bind-time SQL tests**

In `test/sql/xmla_surface.test`, directly above the comment line that begins `# A port outside range is refused`, add:

```
# Chunk arguments are checked at bind, before any connection is attempted.
statement error
SELECT * FROM xmla_execute('host=example.invalid', 'EVALUATE x', chunk_size := 2);
----
need chunk_column

statement error
SELECT * FROM xmla_execute('host=example.invalid', 'EVALUATE x', chunk_column := 'not a column');
----
chunk_column must be

statement error
SELECT * FROM xmla_execute('host=example.invalid', 'EVALUATE x', chunk_column := 'Shop[City]', chunk_values := []);
----
chunk_values is empty

statement error
SELECT * FROM xmla_execute('host=example.invalid', 'EVALUATE x', chunk_column := 'Shop[City]', chunk_values := 'Leeds');
----
chunk_values must be a list

statement error
SELECT * FROM xmla_execute('host=example.invalid', 'EVALUATE x', chunk_column := 'Shop[City]', chunk_values := ['Leeds'], chunk_from := 'A');
----
apply to discovered values

statement error
SELECT * FROM xmla_execute('host=example.invalid', 'EVALUATE x', chunk_column := 'Shop[City]', chunk_values := ['Leeds'], chunk_size := 0);
----
chunk_size must be 1 or more

statement error
SELECT * FROM xmla_execute('host=example.invalid', 'EVALUATE x', chunk_column := '[Shop].[City]', chunk_values := ['Leeds']);
----
the statement is DAX

```

These run only in a full extension build (`make test`), which this plan does not do. They are written so that a later full build covers the bind errors.

- [ ] **Step 4: Re-run the unit tests**

Run the test command. Expected last line: `170 case(s), 0 failed`.

- [ ] **Step 5: Commit**

```bash
git add src/xmla_functions.cpp test/sql/xmla_surface.test
git commit -m "xmla_execute: chunk_column, chunk_values, chunk_from, chunk_to, chunk_size"
```

---

### Task 5: Reference documentation

**Files:**
- Modify: `website/docs/reference/functions.md`

- [ ] **Step 1: Extend the signature**

In `website/docs/reference/functions.md`, in the `xmla_execute` code block, replace the line

```
             [, types := 'server' | 'text'] [, names := 'short' | 'full'])
```

with

```
             [, types := 'server' | 'text'] [, names := 'short' | 'full']
             [, chunk_column := ...] [, chunk_values := [...]]
             [, chunk_from := ...] [, chunk_to := ...] [, chunk_size := N])
```

- [ ] **Step 2: Add the section**

Directly above the line ``## `ATTACH` ``, add:

````markdown
### Splitting a statement into chunks

A server may cancel a query that runs too long. `chunk_column` makes
`xmla_execute` send the statement several times, each restricted to some values
of one column, and return all the rows as one result.

| Argument | Meaning |
|---|---|
| `chunk_column` | The column to split on: `'Table'[Column]` for a DAX statement, `[Dimension].[Hierarchy]` for MDX. |
| `chunk_values` | The values, in the order to run them. A list of numbers is sent as numbers, a list of dates as dates, anything else as text. Leave it out to use every value the column has. |
| `chunk_from`, `chunk_to` | Inclusive bounds on the values found when `chunk_values` is left out, compared as text. |
| `chunk_size` | Values per query. Default 1. |

```sql
SELECT * FROM xmla_execute('secret=ssas',
    'EVALUATE SUMMARIZECOLUMNS(''Calendar''[Month Key], ''Shop''[City], "Units", [Units])',
    catalog := 'Sales',
    chunk_column := '''Calendar''[Month Key]',
    chunk_from := '202507', chunk_to := '202603');
```

Write the statement as a normal query with no filter on the chunk column. The
restriction is added for you:

- **DAX:** the table expression after `EVALUATE` is wrapped in
  `CALCULATETABLE(..., 'Table'[Column] IN {values})`. A `DEFINE` block and a
  trailing `ORDER BY` stay where they are. A statement with more than one
  `EVALUATE` is refused.
- **MDX:** the cube in `FROM` is replaced by a subselect over the chunk's
  members. A subselect is not always the same as a filter: a calculated member
  that looks outside the current selection can give a different number.
- **Placeholder:** if the statement contains `{{chunk}}`, the values are written
  there and nothing is wrapped: `'Table'[Column] IN {{chunk}}` in DAX, or
  `{{chunk}} ON ROWS` in MDX, where it becomes a set of members.

A list computed in SQL is passed through a variable, because table function
arguments must be constants:

```sql
SET VARIABLE months = (SELECT list(m) FROM my_months);
SELECT * FROM xmla_execute('secret=ssas', '...', chunk_column := 'Calendar[Month Key]',
                           chunk_values := getvariable('months'));
```

Things to know:

- All chunks run on one connection, one after another, when the query is
  planned. Rows come back in chunk order. Nothing is returned until every chunk
  has finished, and `EXPLAIN` or `DESCRIBE` runs them all.
- An error from the server on any chunk fails the statement and is not retried.
  The message names the chunk and how long it ran:
  `chunk 7 of 9 (202601) failed after 300 s: ...`. A dropped connection is
  retried once.
- Leaving out `chunk_values` uses every value the column has, including ones
  with no data, each of which costs a query. Blank values are skipped, so rows
  whose chunk column is blank are not returned; list the values explicitly if
  you need them. If no value is found within the bounds it is an error.
- `chunk_from` and `chunk_to` cannot be combined with `chunk_values`.

````

- [ ] **Step 3: Commit and push the fork branch**

```bash
git add website/docs/reference/functions.md
git commit -m "Document chunked xmla_execute"
git push -u origin claude/chunked-execute
git rev-parse HEAD
```

Keep the full commit id that `git rev-parse` prints; Task 6 needs it.

---

### Task 6: Ship it and check it against the server

**Files (in `/home/user/wh2`):**
- Modify: `spikes/03-ssas-xmla/patched/Dockerfile`
- Modify: `spikes/03-ssas-xmla/patched/README.md`
- Modify: `spikes/03-ssas-xmla/HANDOVER.md`

- [ ] **Step 1: Point the image at the new commit**

In `spikes/03-ssas-xmla/patched/Dockerfile`, change the value of `ARG XMLA_REF=` from `347f118b65b83604aad08726347fef54c19787e9` to the full commit id from Task 5.

- [ ] **Step 2: Record it in the READMEs**

In `spikes/03-ssas-xmla/patched/README.md`, directly above the line `## Capturing what the server sends`, add:

```markdown
## Chunked queries

The fifth to ninth commits (branch `claude/chunked-execute`). `xmla_execute` can split one statement into several server queries on the values of a column, to stay under a server's query time limit. Arguments: `chunk_column`, `chunk_values`, `chunk_from`, `chunk_to`, `chunk_size`. Design and plan: `docs/plans/2026-12-17-ssas-chunked-queries-design.md` and `-plan.md`. Reference: `website/docs/reference/functions.md` in the fork.

The statement building and the chunk loop have unit tests (170 pass, 18 of them new). The DuckDB side was compile-checked only. Not yet run against the server.

```

In the same file, change ``Branch `claude/types-and-names` of the fork, four commits on top of upstream`` to ``Branch `claude/chunked-execute` of the fork, nine commits on top of upstream``.

In `spikes/03-ssas-xmla/HANDOVER.md`, in the "Still open" list, add this item at the top:

```markdown
- **Chunked queries are built but untested against the server.** See "Chunked queries" in `patched/README.md`. The five checks to run are in `docs/plans/2026-12-17-ssas-chunked-queries-plan.md`, Task 6.
```

- [ ] **Step 3: Commit, push, and wait for the image**

```bash
cd /home/user/wh2 && git add spikes/03-ssas-xmla/patched spikes/03-ssas-xmla/HANDOVER.md
git commit -m "SSAS patched image: chunked xmla_execute"
git push -u origin claude/vibrant-tesla-2it43d
```

Then check the "ssas-test patched image" workflow run for that commit until it completes:

```bash
gh api "repos/druarnfield/wh2/actions/runs?per_page=1" --jq '.workflow_runs[0] | "\(.name) \(.status) \(.conclusion) \(.head_sha[0:7])"'
```

Expected: `ssas-test patched image completed success <sha>` within about three minutes while the build cache is warm (about 15 if it has expired). A failure here is most likely a compile error in `src/xmla_functions.cpp` that the syntax check did not catch; read the failed job's log, fix in the fork, and repeat from Task 5 Step 3.

- [ ] **Step 4: Hand the server checks to the user**

These need the real server, so the user runs them. Each uses the `sql` command of the image. In every one, `/queries/plain.dax` is a DAX query with **no** filter on the chunk column, and the capitalised names are for the user to replace. Give the user the commands below with a one-line explanation of each, and ask for the outputs with names trimmed as they see fit.

Check 1, the DAX wrapper against a hand-written filter. `/queries/filtered.dax` is the same query with the filter for one value written by hand. Expected: equal row counts and `differences` = 0.

```bash
docker run --rm --env-file ssas.env -it --user "$(id -u):$(id -g)" -v "$PWD/queries:/queries:ro" \
  ghcr.io/druarnfield/wh2-ssas-test:patched sql "
    SET VARIABLE p = (SELECT trim(content, E' \n\r\t;') FROM read_text('/queries/plain.dax'));
    SET VARIABLE f = (SELECT trim(content, E' \n\r\t;') FROM read_text('/queries/filtered.dax'));
    CREATE TEMP TABLE chunked AS FROM xmla_execute('secret=ssas', getvariable('p'), catalog := getenv('SSAS_CATALOG'),
        chunk_column := 'TABLE[COLUMN]', chunk_values := ['VALUE']);
    CREATE TEMP TABLE byhand AS FROM xmla_execute('secret=ssas', getvariable('f'), catalog := getenv('SSAS_CATALOG'));
    SELECT (SELECT count(*) FROM chunked) AS chunked_rows, (SELECT count(*) FROM byhand) AS byhand_rows,
      (SELECT count(*) FROM ((SELECT sum(TRY_CAST(COLUMNS(*) AS DOUBLE)) FROM chunked)
        EXCEPT (SELECT sum(TRY_CAST(COLUMNS(*) AS DOUBLE)) FROM byhand))) AS differences;"
```

Check 2, the MDX subselect against a hand-written member. The same command with `/queries/plain.mdx` and `/queries/filtered.mdx`, and `chunk_column := '[DIMENSION].[HIERARCHY]'`. Expected: the same.

Check 3, several chunks against one unchunked run. In the Check 1 command, give `chunk_values` three values, and make `filtered.dax` filter on the same three by hand. Expected: the same.

Check 4, discovery with bounds. Expected: the row count of Check 3 when the bounds cover the same three values.

```bash
docker run --rm --env-file ssas.env -it --user "$(id -u):$(id -g)" -v "$PWD/queries:/queries:ro" \
  ghcr.io/druarnfield/wh2-ssas-test:patched sql "
    SET VARIABLE p = (SELECT trim(content, E' \n\r\t;') FROM read_text('/queries/plain.dax'));
    SELECT count(*) FROM xmla_execute('secret=ssas', getvariable('p'), catalog := getenv('SSAS_CATALOG'),
        chunk_column := 'TABLE[COLUMN]', chunk_from := 'FIRST', chunk_to := 'LAST');"
```

Check 5, the server's time-limit error. Run any query known to exceed the limit as a single chunk and paste the error text. Expected: an error beginning `chunk 1 of 1 (VALUE) failed after 300 s:` followed by the server's own message. The text of that message is what is wanted.

- [ ] **Step 5: Record the outcome**

When the user reports results, update the "Chunked queries" section of `patched/README.md` and the `HANDOVER.md` item with what passed and what did not, using counts only and no real names, then commit and push wh2.

If Check 1 fails because the server rejects `SUMMARIZECOLUMNS` inside `CALCULATETABLE`, the placeholder is the route for DAX: the user writes `'TABLE'[COLUMN] IN {{chunk}}` as a filter argument in the query. Record that in both files and in `functions.md` in the fork.

---

## Spec coverage

| Design section | Task |
|---|---|
| Interface: five arguments, bind errors | 4 |
| Value literals: text, number, date; escaping | 1 |
| Building each chunk's query: placeholder, DAX wrapper, MDX wrapper, language check | 1, 4 |
| Read-only check on every built query | Already done by `Session::Execute`, which Task 3 calls for each chunk |
| Discovering values, blank dropped, sorted, bounds, none found is an error | 1 (`SortAndBound`), 4 (`DiscoverChunkValues`) |
| One connection, in order, grouped by `chunk_size` | 1 (`GroupValues`), 3 |
| Combining columns by name and widening types | 2 |
| Cancellation between chunks | 3 (`before_chunk`), 4 (`InterruptCheck`) |
| Server error not retried, chunk named, running time | 3 |
| Dropped connection retried once | 3 |
| Reference documentation | 5 |
| Unit tests | 1, 2, 3 |
| Server checks 1 to 5 | 6 |

One thing is done differently from the design, on purpose: a connection failure that happens after the connection's timeout has elapsed is treated as a timeout and is not retried, so a chunk the client gave up on is not run a second time.
