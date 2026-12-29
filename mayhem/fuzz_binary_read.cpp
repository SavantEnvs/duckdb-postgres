// libFuzzer harness: DuckDB's read_postgres_binary() table function, i.e. the PGCOPY binary parser
// (PostgresBinaryFileReader -> PostgresBinaryParser::ReadChunk). The first input byte picks the column
// schema, the rest is the file body (a PGCOPY file, header included).
#include "duckdb.hpp"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string>

using namespace duckdb;

static const char *kSchemas[] = {
    "i: 'INTEGER', t: 'VARCHAR'",
    "d: 'DECIMAL(18,3)'",
    "d: 'DECIMAL(38,10)'",
    "a: 'DECIMAL(4,1)', b: 'DECIMAL(9,2)'",
    "ts: 'TIMESTAMP', tz: 'TIMESTAMPTZ'",
    "d: 'DATE', t: 'TIME', tt: 'TIMETZ'",
    "l: 'BIGINT[]'",
    "l: 'VARCHAR[]'",
    "s: 'STRUCT(a INTEGER, b VARCHAR)'",
    "i: 'INTERVAL', u: 'UUID'",
    "b: 'BOOLEAN', s: 'SMALLINT', i: 'BIGINT', f: 'FLOAT', d: 'DOUBLE'",
    "b: 'BLOB', v: 'VARCHAR'",
    "l: 'DECIMAL(18,3)[]'",
    "d: 'DOUBLE'",
    "e: 'ENUM(''a'', ''b'', ''c'')'",
    "l: 'TIMESTAMP[][]'",
};
static const size_t kNumSchemas = sizeof(kSchemas) / sizeof(kSchemas[0]);

static DuckDB *g_db = nullptr;
static char g_path[512];

extern "C" int LLVMFuzzerInitialize(int *, char ***) {
	DBConfig config;
	config.SetOptionByName("threads", Value::BIGINT(1));
	config.SetOptionByName("autoinstall_known_extensions", Value::BOOLEAN(false));
	config.SetOptionByName("autoload_known_extensions", Value::BOOLEAN(false));
	g_db = new DuckDB(nullptr, &config);
	const char *tmp = getenv("TMPDIR");
	snprintf(g_path, sizeof(g_path), "%s/pgbin-XXXXXX", tmp ? tmp : "/tmp");
	int fd = mkstemp(g_path);
	if (fd < 0) {
		perror("mkstemp");
		abort();
	}
	close(fd);
	return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
	if (size < 2) {
		return -1;
	}
	FILE *f = fopen(g_path, "wb");
	if (!f) {
		abort();
	}
	fwrite(data + 1, 1, size - 1, f);
	fclose(f);

	std::string sql = std::string("SELECT * FROM read_postgres_binary('") + g_path + "', columns={" +
	                  kSchemas[data[0] % kNumSchemas] + "})";
	try {
		Connection con(*g_db);
		auto result = con.Query(sql);
		(void)result;
	} catch (std::exception &) {
	}
	return 0;
}
