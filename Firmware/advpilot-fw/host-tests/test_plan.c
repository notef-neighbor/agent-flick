#include <assert.h>
#include <stdio.h>
#include <string.h>

#include "advp.h"

static int failures;

static void expect(const char *text, advp_plan_error_t want, const char *want_line, int types, int guarded)
{
    char line[ADVP_PLAN_MAX_BYTES + 1];
    advp_plan_info_t info = { 0 };
    advp_plan_error_t got = advp_plan_check(text, line, sizeof(line), &info);
    int ok = got == want;
    if (ok && want == ADVP_PLAN_OK) {
        ok = (!want_line || strcmp(line, want_line) == 0) && info.types == !!types && info.guarded_tap == !!guarded;
    }
    if (!ok) {
        failures++;
        printf("FAIL: got %s, wanted %s\n", advp_plan_error_name(got), advp_plan_error_name(want));
    }
}

int main(void)
{
    expect("ADVPILOT 1; OPEN Settings; TAP Battery; SEE Low Power Mode; END", ADVP_PLAN_OK,
           "ADVPILOT 1; OPEN Settings; TAP Battery; SEE Low Power Mode; END", 0, 0);
    expect("```\nadvpilot 1\n1. open Settings | 設定\n2) tap  General|一般 \n3: back\n4 scroll down\nwait 1.5\nend\n```", ADVP_PLAN_OK,
           "ADVPILOT 1; OPEN Settings | 設定; TAP General | 一般; BACK; SCROLL DOWN; WAIT 1.5; END", 0, 0);
    expect("ADVPILOT 1; TYPE \"hello world\"; ENTER; END", ADVP_PLAN_OK,
           "ADVPILOT 1; TYPE \"hello world\"; ENTER; END", 1, 0);
    expect("ADVPILOT 1; TAP Send; END", ADVP_PLAN_OK, NULL, 0, 1);
    expect("ADVPILOT 1; TAP Sender; END", ADVP_PLAN_OK, NULL, 0, 0);
    expect("ADVPILOT 1; TAP Sign Out; END", ADVP_PLAN_OK, NULL, 0, 1);
    expect("ADVPILOT 1; TAP 送信する; END", ADVP_PLAN_OK, NULL, 0, 1);
    expect("ADVPILOT 1; TAP Display; END", ADVP_PLAN_OK, NULL, 0, 0);
    expect("", ADVP_PLAN_EMPTY, NULL, 0, 0);
    expect("OPEN Settings; END", ADVP_PLAN_MISSING_HEADER, NULL, 0, 0);
    expect("ADVPILOT 2; HOME; END", ADVP_PLAN_UNSUPPORTED_VERSION, NULL, 0, 0);
    expect("ADVPILOT 1; HOME", ADVP_PLAN_MISSING_END, NULL, 0, 0);
    expect("ADVPILOT 1; END", ADVP_PLAN_EMPTY, NULL, 0, 0);
    expect("ADVPILOT 1; HOME; END; HOME", ADVP_PLAN_TEXT_AFTER_END, NULL, 0, 0);
    expect("ADVPILOT 1; SWIPE left; END", ADVP_PLAN_UNKNOWN_VERB, NULL, 0, 0);
    expect("ADVPILOT 1; move 10 0 9; END", ADVP_PLAN_UNKNOWN_VERB, NULL, 0, 0);
    expect("ADVPILOT 1; HOME now; END", ADVP_PLAN_UNEXPECTED_ARGUMENT, NULL, 0, 0);
    expect("ADVPILOT 1; TAP; END", ADVP_PLAN_MISSING_ARGUMENT, NULL, 0, 0);
    expect("ADVPILOT 1; TAP a|b|c|d|e; END", ADVP_PLAN_TOO_MANY_ALTERNATIVES, NULL, 0, 0);
    expect("ADVPILOT 1; TAP a||b; END", ADVP_PLAN_LABEL_LENGTH, NULL, 0, 0);
    expect("ADVPILOT 1; TAP 0123456789012345678901234567890123456789x; END", ADVP_PLAN_LABEL_LENGTH, NULL, 0, 0);
    expect("ADVPILOT 1; OPEN 設定; END", ADVP_PLAN_NOT_TYPEABLE, NULL, 0, 0);
    expect("ADVPILOT 1; SCROLL left; END", ADVP_PLAN_MISSING_ARGUMENT, NULL, 0, 0);
    expect("ADVPILOT 1; WAIT 0.1; END", ADVP_PLAN_BAD_NUMBER, NULL, 0, 0);
    expect("ADVPILOT 1; WAIT 5.1; END", ADVP_PLAN_BAD_NUMBER, NULL, 0, 0);
    expect("ADVPILOT 1; WAIT 1e0; END", ADVP_PLAN_BAD_NUMBER, NULL, 0, 0);
    expect("ADVPILOT 1; WAIT 5; END", ADVP_PLAN_OK, "ADVPILOT 1; WAIT 5; END", 0, 0);
    expect("ADVPILOT 1; TYPE \"日本語\"; END", ADVP_PLAN_NOT_TYPEABLE, NULL, 0, 0);
    expect("ADVPILOT 1; TAP a\x01" "b; END", ADVP_PLAN_BAD_BYTE, NULL, 0, 0);
    expect("ADVPILOT 1; HOME; HOME; HOME; HOME; HOME; HOME; HOME; HOME; HOME; HOME; HOME; HOME; HOME; HOME; HOME; HOME; HOME; END",
           ADVP_PLAN_TOO_MANY_STEPS, NULL, 0, 0);
    printf(failures ? "%d failure(s)\n" : "plan: all cases pass\n", failures);
    return failures != 0;
}
