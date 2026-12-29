// Leak detection is off for every target in this fleet (ASan + UBSan stay active).
extern "C" int __lsan_is_turned_off() { return 1; }
