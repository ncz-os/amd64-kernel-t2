// SPDX-License-Identifier: GPL-2.0-only
#include <errno.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef int8_t s8;
typedef int16_t s16;
typedef int32_t s32;
typedef int64_t s64;
typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;
typedef u32 smc_key;

#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define BIT(n) (1UL << (n))
#define GENMASK(hi, lo) (BIT((hi) + 1) - BIT(lo))
#define min_t(type, a, b) ((type)(a) < (type)(b) ? (type)(a) : (type)(b))
/* Keep the arithmetic conversions in sync with linux/math.h. */
#define mult_frac(x, n, d) ({ \
	typeof(x) x_ = (x); \
	typeof(n) n_ = (n); \
	typeof(d) d_ = (d); \
	typeof(x_) q = x_ / d_; \
	typeof(x_) r = x_ % d_; \
	q * n_ + r * n_ / d_; \
})
#define div_s64(value, divisor) ((s64)(value) / (int32_t)(divisor))
#define clamp_t(type, value, lo, hi) ({ \
	type v_ = (value); \
	v_ < (type)(lo) ? (type)(lo) : v_ > (type)(hi) ? (type)(hi) : v_; \
})
#define sign_extend32(value, n) ((int32_t)((value) << (31 - (n))) >> (31 - (n)))
#define ERR_PTR(err) ((void *)(intptr_t)(err))
#define PTR_ERR(ptr) ((long)(intptr_t)(ptr))
#define IS_ERR(ptr) ((uintptr_t)(ptr) >= (uintptr_t)-4095)

#include "t2_platform_constants.h"
#include "t2smc_range.h"
#define scnprintf snprintf
enum { T2SMC_DGPU, T2SMC_IGPU };

struct t2smc_device {
	u32 raw;
	bool optional_present;
	int lookup_error;
	int flag_read_error;
	u8 cause;
	u8 flag;
	u16 fixed;
	const char *sensor_type;
	unsigned int writes;
	int reported_cause;
	unsigned int warnings;
};

struct t2smc_entry {
	const char *type;
	u8 len;
};

static struct t2smc_entry *t2smc_get_entry_by_key(struct t2smc_device *t2,
					       const char *key)
{
	static struct t2smc_entry entry = { FLOAT_TYPE, 4 };

	(void)key;
	entry.type = t2->sensor_type ? t2->sensor_type : FLOAT_TYPE;
	entry.len = t2->sensor_type ? 2 : 4;
	return &entry;
}

static int t2smc_read_key(struct t2smc_device *t2, const char *key, u8 *buf, u8 len)
{
	if (!strcmp(key, T2SMC_SHUTDOWN_CAUSE)) {
		*buf = t2->cause;
	} else if (!strcmp(key, T2SMC_SHUTDOWN_FLAG)) {
		if (t2->flag_read_error)
			return t2->flag_read_error;
		*buf = t2->flag;
	} else {
		memcpy(buf, &t2->raw, len);
	}
	return 0;
}

static int t2smc_write_key(struct t2smc_device *t2, const char *key,
			  const u8 *buf, u8 len)
{
	(void)key;
	(void)buf;
	(void)len;
	t2->writes++;
	return 0;
}

static int t2smc_has_key(struct t2smc_device *t2, const char *key, bool *present)
{
	if (!strcmp(key, T2SMC_SHUTDOWN_CAUSE)) {
		*present = true;
		return 0;
	}
	if (t2->lookup_error)
		return t2->lookup_error;
	*present = t2->optional_present;
	return 0;
}

static int t2smc_read_be16(struct t2smc_device *t2, const char *key, u16 *fixed)
{
	(void)key;
	*fixed = t2->fixed;
	return 0;
}

#define dev_warn(dev, ...) (t2->warnings++)
#define dev_info(dev, format, cause, ...) (t2->reported_cause = (cause))

static const struct {
	s8 cause;
	bool apple;
	const char *desc;
} t2smc_shutdown_causes[] = {
	{ T2SMC_CAUSE_ONE_SHOT, true, "shutdown" },
};

#include "t2_platform_functions.h"

static int failures;

static void check(const char *name, bool passed)
{
	printf("%s %s\n", passed ? "ok" : "FAIL", name);
	failures += !passed;
}

static bool scaled_eq(u32 raw, long scale, long expected)
{
	struct t2smc_device t2 = { .raw = raw };
	long value = 0;

	return !t2smc_read_scaled(&t2, "TEST", scale, &value) && value == expected;
}

static void test_scaled_float(void)
{
	/* These values cross the signed boundary after the units conversion. */
	u32 large = (sizeof(long) == 8 ? 127U + 54 : 127U + 22) << 23;
	u32 boundary = (127U + sizeof(long) * CHAR_BIT - 1) << 23;

	check("SMC float saturates negative readings to LONG_MIN",
	      scaled_eq(large | BIT(31), 1000, LONG_MIN));
	check("SMC float handles exactly LONG_MIN",
	      scaled_eq(boundary | BIT(31), 1, LONG_MIN));
	check("SMC float saturates positive readings to LONG_MAX",
	      scaled_eq(large, 1000, LONG_MAX));
	check("SMC float scales negative fractions",
	      scaled_eq(0xbfc00000, 1000000, -1500000));
}

static void test_gpu_steps(void)
{
	struct t2smc_device t2 = {};

	check("SMC GPU step keys use the legacy mapping when HE2N is absent",
	      !strcmp(t2smc_gpu_steps_key(&t2, T2SMC_DGPU), T2SMC_PLIMIT_EGPU_STEPS) &&
	      !strcmp(t2smc_gpu_steps_key(&t2, T2SMC_IGPU), T2SMC_PLIMIT_IGPU_STEPS));
	t2.optional_present = true;
	check("SMC GPU step keys use the alternate mapping when HE2N is present",
	      !strcmp(t2smc_gpu_steps_key(&t2, T2SMC_DGPU), T2SMC_PLIMIT_EGPU3_STEPS) &&
	      !strcmp(t2smc_gpu_steps_key(&t2, T2SMC_IGPU), T2SMC_PLIMIT_EGPU_STEPS));
	t2.lookup_error = -EIO;
	check("SMC GPU step key selection returns a lookup error",
	      PTR_ERR(t2smc_gpu_steps_key(&t2, T2SMC_DGPU)) == -EIO &&
	      PTR_ERR(t2smc_gpu_steps_key(&t2, T2SMC_IGPU)) == -EIO);
}

static void test_fan_float(void)
{
	struct t2smc_device t2 = { .raw = 0x447a3000 };
	unsigned int speed;

	check("SMC fan float decoding truncates a normal fractional speed",
	      !t2smc_read_fan(&t2, 0, T2SMC_FAN_OPT_MAX, &speed) && speed == 1000);
	t2.raw = 0x4b800001;
	check("SMC fan float decoding preserves large in-range speeds",
	      !t2smc_read_fan(&t2, 0, T2SMC_FAN_OPT_MAX, &speed) && speed == (1U << 24) + 2);
	t2.raw = 0x4f800000;
	check("SMC rejects a fan reading above the unsigned speed range",
	      t2smc_read_fan(&t2, 0, T2SMC_FAN_OPT_MAX, &speed) == -ERANGE);
	check("SMC fan float encoding keeps the significand above bit 23",
	      u32_to_float((1U << 24) + 2) == 0x4b800001);
}

static void test_scaled_fixed(void)
{
	struct t2smc_device t2 = { .sensor_type = "sp78", .fixed = (u16)-385 };
	long value;

	check("SMC scales signed fixed-point readings with a negative fraction",
	      !t2smc_read_scaled(&t2, "TEST", 1000, &value) && value == -1503);
	t2.fixed = 384;
	check("SMC scales positive signed fixed-point readings",
	      !t2smc_read_scaled(&t2, "TEST", 1000, &value) && value == 1500);
	t2.sensor_type = "fp88";
	t2.fixed = 0xff80;
	check("SMC scales unsigned fixed-point readings with the high bit set",
	      !t2smc_read_scaled(&t2, "TEST", 1000, &value) && value == 255500);
}

static void test_raw_write_filter(void)
{
	const char *const suffixes[] = { "Mn", "Mx", "Tg", "Md" };
	char key[] = "F000";
	bool denied = true;

	for (int fan = 0; fan < T2SMC_MAX_FANS; fan++) {
		key[1] = '0' + fan;
		for (size_t i = 0; i < ARRAY_SIZE(suffixes); i++) {
			memcpy(key + 2, suffixes[i], 2);
			if (!t2smc_key_write_denied(t2smc_str_to_key(key))) {
				printf("Missing write restriction for %s\n", key);
				denied = false;
			}
		}
	}
	check("SMC restricts raw writes to fan controls at every index", denied);
	check("SMC keeps the global fan mode and clock offset write restrictions",
	      t2smc_key_write_denied(t2smc_str_to_key("FS! ")) &&
	      t2smc_key_write_denied(t2smc_str_to_key("CLKO")));
	check("SMC leaves unrelated keys to the normal raw write checks",
	      !t2smc_key_write_denied(t2smc_str_to_key("F2Ac")) &&
	      !t2smc_key_write_denied(t2smc_str_to_key("FNum")) &&
	      !t2smc_key_write_denied(t2smc_str_to_key("A2Md")));
	check("SMC restricts raw writes to all GPU step count keys",
	      t2smc_key_write_denied(t2smc_str_to_key(T2SMC_PLIMIT_EGPU_STEPS)) &&
	      t2smc_key_write_denied(t2smc_str_to_key(T2SMC_PLIMIT_EGPU3_STEPS)) &&
	      t2smc_key_write_denied(t2smc_str_to_key(T2SMC_PLIMIT_IGPU_STEPS)));
	check("SMC restricts raw writes to both CPU floor keys",
	      t2smc_key_write_denied(t2smc_str_to_key(T2SMC_CPU_TURBO_STATES)) &&
	      t2smc_key_write_denied(t2smc_str_to_key(T2SMC_CPU_FLOOR_STATES)));
}

static void test_shutdown_cause(void)
{
	struct t2smc_device t2 = {
		.reported_cause = INT_MIN, .lookup_error = -EIO, .cause = T2SMC_CAUSE_ONE_SHOT,
	};

	t2smc_log_shutdown_cause(&t2);
	check("SMC reports the shutdown cause when flag lookup fails",
	      t2.reported_cause == (s8)T2SMC_CAUSE_ONE_SHOT && t2.warnings == 1);
	check("SMC preserves the shutdown record when flag lookup fails", !t2.writes);

	t2 = (struct t2smc_device){ .reported_cause = INT_MIN, .cause = T2SMC_CAUSE_ONE_SHOT };
	t2smc_log_shutdown_cause(&t2);
	check("SMC reports and resets a one-shot cause when the flag is absent",
	      t2.reported_cause == (s8)T2SMC_CAUSE_ONE_SHOT && t2.writes == 1 && !t2.warnings);

	t2 = (struct t2smc_device){
		.reported_cause = INT_MIN, .cause = T2SMC_CAUSE_FLAGGED,
		.optional_present = true, .flag_read_error = -EIO,
	};
	t2smc_log_shutdown_cause(&t2);
	check("SMC reports the recorded cause and preserves the record when the flag read fails",
	      t2.reported_cause == (s8)T2SMC_CAUSE_FLAGGED && !t2.writes && t2.warnings == 1);

	t2.flag_read_error = 0;
	t2smc_log_shutdown_cause(&t2);
	check("SMC reports a reset when the flag is successfully read as zero",
	      t2.reported_cause == T2SMC_CAUSE_RESET && !t2.writes);
	t2.flag = 1;
	t2smc_log_shutdown_cause(&t2);
	check("SMC reports and clears a confirmed shutdown flag",
	      t2.reported_cause == (s8)T2SMC_CAUSE_FLAGGED && t2.writes == 1);
}

int main(void)
{
	test_scaled_float();
	test_scaled_fixed();
	test_fan_float();
	test_gpu_steps();
	test_raw_write_filter();
	test_shutdown_cause();
	return failures ? 1 : 0;
}
