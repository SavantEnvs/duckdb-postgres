// libFuzzer harness: the postgres_hstore_get / postgres_hstore_to_json scalar functions
// (hand-written hstore text tokenizer, src/postgres_hstore.cpp). Input = key, a NUL byte, then the
// hstore text; without a NUL the key is "a".
#include "duckdb.hpp"

#include <stdint.h>
#include <string.h>
#include <string>

using namespace duckdb;

static DuckDB *g_db = nullptr;

extern "C" int LLVMFuzzerInitialize(int *, char ***) {
	DBConfig config;
	config.SetOptionByName("threads", Value::BIGINT(1));
	config.SetOptionByName("autoinstall_known_extensions", Value::BOOLEAN(false));
	config.SetOptionByName("autoload_known_extensions", Value::BOOLEAN(false));
	g_db = new DuckDB(nullptr, &config);
	return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
	const uint8_t *nul = (const uint8_t *)memchr(data, 0, size);
	std::string key = "a", text;
	if (nul) {
		key.assign((const char *)data, nul - data);
		text.assign((const char *)nul + 1, size - (nul - data) - 1);
	} else {
		text.assign((const char *)data, size);
	}
	Value vkey, vtext;
	try {
		// DuckDB's VARCHAR contract is valid UTF-8; Value() throws otherwise.
		vkey = Value(key);
		vtext = Value(text);
	} catch (std::exception &) {
		return -1;
	}
	try {
		Connection con(*g_db);
		auto get = con.Query("SELECT postgres_hstore_get($1, $2)", vtext, vkey);
		auto json = con.Query("SELECT postgres_hstore_to_json($1)", vtext);
		(void)get;
		(void)json;
	} catch (std::exception &) {
	}
	return 0;
}
