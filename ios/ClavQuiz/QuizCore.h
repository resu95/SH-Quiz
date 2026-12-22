// C-Schnittstelle des Rust-Kerns (core/src/lib.rs). Antwort von quiz_call:
// 4 Byte Länge (little endian), dann UTF-8-JSON; mit quiz_free(ptr, 4 + Länge) freigeben.
#include <stddef.h>
#include <stdint.h>

uint8_t *quiz_call(const uint8_t *ptr, size_t len);
void quiz_free(uint8_t *ptr, size_t size);
