#include "advp.h"

#include <ctype.h>
#include <stdio.h>
#include <string.h>

/* Words that mark a TAP as guarded_tap. Nothing acts on the mark yet: jobs go straight to QUEUED
 * (advp_jobs.c), and the app's SafetyPolicy list (Sources/Core/PilotPlan.swift) is empty, so no step is
 * refused for these words. */
static const char *const GUARDED_WORDS[] = {
    "delete", "erase", "remove", "reset", "purchase", "buy", "pay", "send", "submit", "post", "transfer",
    "sign out", "log out", "password", "passcode", "uninstall", "confirm", "agree", "allow", "subscribe",
    "call", "order",
};
static const char *const GUARDED_PARTS[] = {
    "削除", "消去", "リセット", "初期化", "購入", "支払", "送信", "投稿", "振込", "送金", "サインアウト", "ログアウト",
    "パスワード", "パスコード", "認証", "同意", "許可", "承認", "登録", "発信", "注文",
};

typedef struct {
    const char *p;
    size_t n;
} span_t;

static span_t trim(span_t s)
{
    while (s.n && (unsigned char)s.p[0] <= ' ') { s.p++; s.n--; }
    while (s.n && (unsigned char)s.p[s.n - 1] <= ' ') s.n--;
    return s;
}

static bool word_is(span_t s, const char *word)
{
    size_t n = strlen(word);
    if (s.n != n) return false;
    for (size_t i = 0; i < n; i++) {
        if (tolower((unsigned char)s.p[i]) != word[i]) return false;
    }
    return true;
}

static size_t utf8_chars(span_t s)
{
    size_t chars = 0;
    for (size_t i = 0; i < s.n; i++) chars += ((unsigned char)s.p[i] & 0xC0) != 0x80;
    return chars;
}

/* "1. OPEN x", "2) TAP y", "3: SEE z" and "4 BACK" lose their number, as in the app's parser. */
static span_t without_step_number(span_t s)
{
    size_t digits = 0;
    while (digits < s.n && isdigit((unsigned char)s.p[digits])) digits++;
    if (digits < 1 || digits > 2) return s;
    size_t i = digits;
    if (i < s.n && (s.p[i] == '.' || s.p[i] == ')' || s.p[i] == ':')) i++;
    size_t body = i;
    while (body < s.n && (unsigned char)s.p[body] <= ' ') body++;
    if (body == i || body >= s.n || !isalpha((unsigned char)s.p[body])) return s;
    return (span_t){ s.p + body, s.n - body };
}

static bool has_word_run(span_t label, const char *entry)
{
    /* Whole ASCII words, so that "Display" and "Sender" stay plain taps. */
    char words[2 * ADVP_PLAN_MAX_LABEL_CHARS * 4 + 2];
    size_t o = 0;
    bool in_word = false;
    words[o++] = ' ';
    for (size_t i = 0; i < label.n && o + 2 < sizeof(words); i++) {
        unsigned char c = (unsigned char)label.p[i];
        if (c < 0x80 && isalpha(c)) {
            words[o++] = (char)tolower(c);
            in_word = true;
        } else if (in_word) {
            words[o++] = ' ';
            in_word = false;
        }
    }
    if (in_word) words[o++] = ' ';
    words[o] = '\0';
    char needle[24];
    snprintf(needle, sizeof(needle), " %s ", entry);
    return strstr(words, needle) != NULL;
}

static bool has_part(span_t label, const char *part)
{
    size_t n = strlen(part);
    for (size_t i = 0; i + n <= label.n; i++) {
        if (memcmp(label.p + i, part, n) == 0) return true;
    }
    return false;
}

static bool guarded(span_t label)
{
    for (size_t i = 0; i < sizeof(GUARDED_WORDS) / sizeof(GUARDED_WORDS[0]); i++) {
        if (has_word_run(label, GUARDED_WORDS[i])) return true;
    }
    for (size_t i = 0; i < sizeof(GUARDED_PARTS) / sizeof(GUARDED_PARTS[0]); i++) {
        if (has_part(label, GUARDED_PARTS[i])) return true;
    }
    return false;
}

typedef struct {
    char *out;
    size_t cap, len;
    bool overflow;
} writer_t;

static void put(writer_t *w, const char *p, size_t n)
{
    if (w->len + n + 1 > w->cap) {
        w->overflow = true;
        return;
    }
    memcpy(w->out + w->len, p, n);
    w->len += n;
    w->out[w->len] = '\0';
}

static void put_str(writer_t *w, const char *s) { put(w, s, strlen(s)); }

/* Labels separated by '|': 1 to 4 of them, each 1 to 40 characters. */
static advp_plan_error_t alternatives(span_t arg, writer_t *w, bool *any_guarded, bool *any_searchable)
{
    if (!arg.n) return ADVP_PLAN_MISSING_ARGUMENT;
    unsigned count = 0;
    size_t start = 0;
    for (size_t i = 0; i <= arg.n; i++) {
        if (i < arg.n && arg.p[i] != '|') continue;
        span_t label = trim((span_t){ arg.p + start, i - start });
        start = i + 1;
        if (++count > ADVP_PLAN_MAX_ALTERNATIVES) return ADVP_PLAN_TOO_MANY_ALTERNATIVES;
        size_t chars = utf8_chars(label);
        if (chars < 1 || chars > ADVP_PLAN_MAX_LABEL_CHARS) return ADVP_PLAN_LABEL_LENGTH;
        if (any_guarded && guarded(label)) *any_guarded = true;
        if (any_searchable) {
            for (size_t k = 0; k < label.n; k++) {
                if ((unsigned char)label.p[k] < 0x80 && isalnum((unsigned char)label.p[k])) *any_searchable = true;
            }
        }
        if (count > 1) put_str(w, " | ");
        put(w, label.p, label.n);
    }
    return ADVP_PLAN_OK;
}

/* 0.2 to 5.0 seconds, written as plain decimals only ("1", "1.5"): the range the app accepts. */
static bool wait_seconds_ok(span_t arg)
{
    unsigned whole = 0, frac = 0, frac_digits = 0, dots = 0;
    if (!arg.n || arg.n > 6) return false;
    for (size_t i = 0; i < arg.n; i++) {
        char c = arg.p[i];
        if (c == '.') {
            if (++dots > 1 || i == 0 || i + 1 == arg.n) return false;
        } else if (!isdigit((unsigned char)c)) {
            return false;
        } else if (dots) {
            if (frac_digits < 3) { frac = frac * 10 + (unsigned)(c - '0'); frac_digits++; }
        } else {
            whole = whole * 10 + (unsigned)(c - '0');
        }
    }
    while (frac_digits < 3) { frac *= 10; frac_digits++; }
    unsigned ms = whole * 1000 + frac;
    return ms >= 200 && ms <= 5000;
}

advp_plan_error_t advp_plan_check(const char *text, char *one_line, size_t cap, advp_plan_info_t *info)
{
    advp_plan_info_t found = { 0 };
    writer_t w = { one_line, cap, 0, false };
    if (cap) one_line[0] = '\0';
    size_t total = text ? strlen(text) : 0;
    if (!total) return ADVP_PLAN_EMPTY;
    if (total > 2 * ADVP_PLAN_MAX_BYTES) return ADVP_PLAN_TOO_LONG;
    for (size_t i = 0; i < total; i++) {
        unsigned char c = (unsigned char)text[i];
        if (c == 0x7F || (c < 0x20 && c != '\n' && c != '\r' && c != '\t')) return ADVP_PLAN_BAD_BYTE;
    }

    unsigned line_no = 0;
    bool ended = false;
    size_t start = 0;
    for (size_t i = 0; i <= total; i++) {
        if (i < total && text[i] != '\n' && text[i] != '\r' && text[i] != ';') continue;
        span_t line = without_step_number(trim((span_t){ text + start, i - start }));
        start = i + 1;
        if (!line.n || (line.n >= 3 && memcmp(line.p, "```", 3) == 0)) continue;
        size_t gap = 0;
        while (gap < line.n && (unsigned char)line.p[gap] > ' ') gap++;
        span_t word = { line.p, gap };
        span_t arg = trim((span_t){ line.p + gap, line.n - gap });

        if (++line_no == 1) {
            if (!word_is(word, "advpilot")) return ADVP_PLAN_MISSING_HEADER;
            if (arg.n != 1 || arg.p[0] != '1') return ADVP_PLAN_UNSUPPORTED_VERSION;
            put_str(&w, "ADVPILOT 1");
            continue;
        }
        if (ended) return ADVP_PLAN_TEXT_AFTER_END;
        put_str(&w, "; ");
        if (word_is(word, "end")) {
            if (arg.n) return ADVP_PLAN_UNEXPECTED_ARGUMENT;
            put_str(&w, "END");
            ended = true;
            continue;
        }
        if (++found.steps > ADVP_PLAN_MAX_STEPS) return ADVP_PLAN_TOO_MANY_STEPS;
        advp_plan_error_t err = ADVP_PLAN_OK;
        if (word_is(word, "home") || word_is(word, "back") || word_is(word, "enter")) {
            if (arg.n) return ADVP_PLAN_UNEXPECTED_ARGUMENT;
            bool enter = word_is(word, "enter");
            put_str(&w, word_is(word, "home") ? "HOME" : enter ? "ENTER" : "BACK");
            found.types |= enter;
        } else if (word_is(word, "open")) {
            bool searchable = false;
            put_str(&w, "OPEN ");
            err = alternatives(arg, &w, NULL, &searchable);
            if (err == ADVP_PLAN_OK && !searchable) err = ADVP_PLAN_NOT_TYPEABLE;
        } else if (word_is(word, "tap")) {
            put_str(&w, "TAP ");
            err = alternatives(arg, &w, &found.guarded_tap, NULL);
        } else if (word_is(word, "see")) {
            put_str(&w, "SEE ");
            err = alternatives(arg, &w, NULL, NULL);
        } else if (word_is(word, "scroll")) {
            if (!word_is(arg, "down") && !word_is(arg, "up")) return ADVP_PLAN_MISSING_ARGUMENT;
            put_str(&w, word_is(arg, "down") ? "SCROLL DOWN" : "SCROLL UP");
        } else if (word_is(word, "wait")) {
            if (!arg.n) return ADVP_PLAN_MISSING_ARGUMENT;
            if (!wait_seconds_ok(arg)) return ADVP_PLAN_BAD_NUMBER;
            put_str(&w, "WAIT ");
            put(&w, arg.p, arg.n);
        } else if (word_is(word, "type")) {
            if (!arg.n) return ADVP_PLAN_MISSING_ARGUMENT;
            if (arg.n >= 2 && arg.p[0] == '"' && arg.p[arg.n - 1] == '"') {
                arg.p++;
                arg.n -= 2;
            }
            if (arg.n < 1 || arg.n > ADVP_PLAN_MAX_TYPED) return ADVP_PLAN_NOT_TYPEABLE;
            for (size_t k = 0; k < arg.n; k++) {
                if (arg.p[k] < ' ' || arg.p[k] > '~') return ADVP_PLAN_NOT_TYPEABLE;
            }
            put_str(&w, "TYPE \"");
            put(&w, arg.p, arg.n);
            put_str(&w, "\"");
            found.types = true;
        } else {
            return ADVP_PLAN_UNKNOWN_VERB;
        }
        if (err != ADVP_PLAN_OK) return err;
    }
    if (!line_no) return ADVP_PLAN_EMPTY;
    if (!ended) return ADVP_PLAN_MISSING_END;
    if (!found.steps) return ADVP_PLAN_EMPTY;
    if (w.overflow || w.len > ADVP_PLAN_MAX_BYTES) return ADVP_PLAN_TOO_LONG;
    if (info) *info = found;
    return ADVP_PLAN_OK;
}

const char *advp_plan_error_name(advp_plan_error_t error)
{
    static const char *const names[] = {
        "ok", "empty", "too_long", "bad_byte", "missing_header", "unsupported_version", "missing_end",
        "text_after_end", "unknown_verb", "missing_argument", "unexpected_argument", "too_many_steps",
        "label_length", "too_many_alternatives", "bad_number", "not_typeable",
    };
    return (unsigned)error < sizeof(names) / sizeof(names[0]) ? names[error] : "invalid";
}
