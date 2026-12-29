// Minimal SQL runner for mayhem/test.sh: runs each argument as a statement on an in-memory DuckDB with
// postgres_scanner linked in, prints rows (values joined by ',', NULL = empty) or "Error: <message>".
#include "duckdb.hpp"
#include <iostream>

using namespace duckdb;

int main(int argc, char **argv) {
	DuckDB db(nullptr);
	Connection con(db);
	for (int i = 1; i < argc; i++) {
		auto result = con.Query(argv[i]);
		if (result->HasError()) {
			std::cout << "Error: " << result->GetError() << std::endl;
			continue;
		}
		for (auto &row : *result) {
			for (idx_t c = 0; c < result->ColumnCount(); c++) {
				auto v = row.GetValue<Value>(c);
				std::cout << (c ? "," : "") << (v.IsNull() ? "" : v.ToString());
			}
			std::cout << "\n";
		}
	}
	return 0;
}
