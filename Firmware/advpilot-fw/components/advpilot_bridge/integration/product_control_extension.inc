// Included by the SDK's main/noise_control.cpp after queue_result() and its JSON builders. Runs on the session
// task: nothing here may block, so everything slow is handed to the bridge's own worker.

static cJSON *advp_param(const char *type, const char *description) {
    cJSON *param = cJSON_CreateObject();
    cJSON_AddStringToObject(param, "type", type);
    cJSON_AddStringToObject(param, "description", description);
    return param;
}

// Only the error's message reaches Muse (the SDK's link.result carries no code), so the code leads the message.
static cJSON *advp_error(const char *code, const char *message) {
    char text[160];
    snprintf(text, sizeof(text), "%s: %s", code, message);
    cJSON *result = cJSON_CreateObject();
    cJSON *error = cJSON_AddObjectToObject(result, "error");
    cJSON_AddBoolToObject(result, "ok", false);
    cJSON_AddStringToObject(error, "code", code);
    cJSON_AddStringToObject(error, "message", text);
    return result;
}

static cJSON *advp_job_result(const advp_job_view_t &job) {
    advp_link_t link;
    advp_link(&link);
    cJSON *result = cJSON_CreateObject();
    cJSON *payload = cJSON_AddObjectToObject(result, "payload");
    cJSON_AddBoolToObject(result, "ok", true);
    cJSON_AddStringToObject(payload, "job_id", job.id);
    cJSON_AddStringToObject(payload, "state", advp_job_state_name(job.state));
    cJSON_AddBoolToObject(payload, "final", job.final);
    cJSON_AddNumberToObject(payload, "age_s", job.age_ms / 1000);
    cJSON_AddBoolToObject(payload, "phone_app_connected", link.app);
    cJSON_AddBoolToObject(payload, "phone_input_ready", link.hid);
    return result;
}

static void advp_register_commands(cJSON *commands) {
    cJSON *run_required = cJSON_CreateObject();
    cJSON_AddItemToObject(run_required, "plan", advp_param("string",
        "Plan text, at most 16 steps: 'ADVPILOT 1; <step>; ...; END'. Steps: HOME | OPEN <app> | TAP <label> | "
        "SEE <label> | BACK | SCROLL UP|DOWN | WAIT <0.2-5 s> | TYPE \"ascii\" | ENTER. Labels are the exact text "
        "on screen; 'a | b' gives alternatives (e.g. English | Japanese)."));
    cJSON *run_optional = cJSON_CreateObject();
    cJSON_AddItemToObject(run_optional, "wait_s", advp_param("integer",
        "Seconds to wait for the end before answering (0-100, default 45)."));
    add_command(commands, "iphone.run",
                "Operate the owner's iPhone: the phone's Adv Pilot app carries out the plan step by step and "
                "checks each step on the screen. Returns job_id and state: verified (every step seen), "
                "not_verified, blocked (refused), or running (ask iphone.status). Screen content is never "
                "returned. One job at a time; only shortly after the owner spoke to the gadget.",
                run_required, run_optional);
    cJSON_AddNumberToObject(cJSON_GetObjectItem(commands, "iphone.run"), "timeout_ms", 120000);

    cJSON *status_optional = cJSON_CreateObject();
    cJSON_AddItemToObject(status_optional, "job_id", advp_param("string", "A job from iphone.run; default: the latest."));
    add_command(commands, "iphone.status",
                "State of an iphone.run job (waiting_confirm, queued, sent, running, verified, not_verified, "
                "blocked, cancelled, expired) and whether the phone's app and Bluetooth input are connected.",
                nullptr, status_optional);

    cJSON *cancel_required = cJSON_CreateObject();
    cJSON_AddItemToObject(cancel_required, "job_id", advp_param("string", "The job to stop."));
    add_command(commands, "iphone.cancel", "Stop an iphone.run job that has not finished.", cancel_required, nullptr);

#if CONFIG_ADVPILOT_STACKCHAN_CAMERA
    add_command(commands, "camera.capture",
                "Capture one still JPEG photo from Stack-Chan's built-in front GC0308 camera (320x240). "
                "Returned as format jpeg-base64 only when explicitly invoked.",
                nullptr, nullptr);
    cJSON_AddNumberToObject(cJSON_GetObjectItem(commands, "camera.capture"), "timeout_ms", 30000);
#endif

#if CONFIG_ADVPILOT_REMOTE_HID
    cJSON *pointer_required = cJSON_CreateObject();
    cJSON_AddItemToObject(pointer_required, "op", advp_param("string",
        "home (top-left corner) | home_down (bottom-left) | move | click | hold | flick (press, move, release) | scroll"));
    cJSON *pointer_optional = cJSON_CreateObject();
    cJSON_AddItemToObject(pointer_optional, "dx", advp_param("integer", "Mouse units right (-2000..2000); about 0.78 pt per unit."));
    cJSON_AddItemToObject(pointer_optional, "dy", advp_param("integer", "Mouse units down (-2000..2000)."));
    cJSON_AddItemToObject(pointer_optional, "speed", advp_param("integer", "Units per report, 1-40 (default 10; 20 for flicks)."));
    cJSON_AddItemToObject(pointer_optional, "ms", advp_param("integer", "hold: milliseconds, 1-2000."));
    add_command(commands, "hid.pointer",
                "Move the iPhone's pointer as a Bluetooth mouse, relative only. The position is unknown until "
                "home/home_down; check the result on the screen you can see before the next step.",
                pointer_required, pointer_optional);
    cJSON *key_required = cJSON_CreateObject();
    cJSON_AddItemToObject(key_required, "key", advp_param("string",
        "enter | esc | tab | backspace | space | up | down | left | right | cmd+space | cmd+a | ctrl+space | eject"));
    add_command(commands, "hid.key", "Press one key or shortcut on the iPhone as a Bluetooth keyboard.",
                key_required, nullptr);
    add_command(commands, "hid.release", "Release every button and key now.", nullptr, nullptr);
#endif
}

static bool advp_string(cJSON *params, const char *key, const char **out, size_t max) {
    cJSON *item = params ? cJSON_GetObjectItem(params, key) : nullptr;
    if (!cJSON_IsString(item) || !item->valuestring || !item->valuestring[0] || strlen(item->valuestring) > max) return false;
    *out = item->valuestring;
    return true;
}

static bool advp_integer(cJSON *params, const char *key, long lo, long hi, long fallback, long *out) {
    cJSON *item = params ? cJSON_GetObjectItem(params, key) : nullptr;
    *out = fallback;
    if (!item) return true;
    if (!cJSON_IsNumber(item) || item->valuedouble != (double)item->valueint || item->valueint < lo || item->valueint > hi) return false;
    *out = item->valueint;
    return true;
}

static bool advp_invoke(const char *command, cJSON *params, noise_ctrl_session_generation_t generation,
                        const char *request_id) {
#if CONFIG_ADVPILOT_STACKCHAN_CAMERA
    if (strcmp(command, "camera.capture") == 0) {
        if (!advp_camera_queue_capture(generation, request_id)) {
            queue_result(generation, request_id, advp_error("camera_capture_failed", "could not start camera capture task"));
        }
        return true;
    }
#endif
    if (strncmp(command, "iphone.", 7) != 0 && strncmp(command, "hid.", 4) != 0) return false;
    cJSON *result = nullptr;
    const char *text = nullptr;
    advp_job_view_t job;

    if (strcmp(command, "iphone.run") == 0) {
        long wait_s;
        char line[ADVP_PLAN_MAX_BYTES + 1], id[ADVP_JOB_ID_MAX];
        advp_plan_info_t info;
        advp_link_t link;
        advp_link(&link);
        if (!advp_string(params, "plan", &text, 2 * ADVP_PLAN_MAX_BYTES) || !advp_integer(params, "wait_s", 0, 100, 45, &wait_s)) {
            result = advp_error("invalid_params", "plan (string) is required; wait_s is 0-100");
        } else if (advp_plan_error_t bad = advp_plan_check(text, line, sizeof(line), &info)) {
            result = advp_error("invalid_plan", advp_plan_error_name(bad));
        } else if (!advp_armed()) {
            result = advp_error("not_armed", "the owner has to hold the talk key on the Cardputer first");
        } else if (!link.app || !link.hid) {
            result = advp_error("phone_not_ready", link.hid ? "open Adv Pilot on the iPhone and start waiting"
                                                             : "the iPhone is not connected as Bluetooth input");
        } else if (const char *refused = advp_job_submit(line, &info, id)) {
            result = advp_error(refused, "the plan was not accepted");
        } else if (wait_s > 0 && advp_job_wait(id, generation, request_id, (uint32_t)wait_s * 1000)) {
            return true;   // answered by the bridge when the job ends, or at the deadline with its state so far
        } else if (advp_job_view(id, &job)) {
            result = advp_job_result(job);
        }
    } else if (strcmp(command, "iphone.status") == 0) {
        bool named = advp_string(params, "job_id", &text, ADVP_JOB_ID_MAX - 1);
        result = advp_job_view(named ? text : nullptr, &job) ? advp_job_result(job) : advp_error("unknown_job", "no such job");
    } else if (strcmp(command, "iphone.cancel") == 0) {
        result = advp_string(params, "job_id", &text, ADVP_JOB_ID_MAX - 1) && advp_job_cancel(text) && advp_job_view(text, &job)
                     ? advp_job_result(job) : advp_error("unknown_job", "no such unfinished job");
    }
#if CONFIG_ADVPILOT_REMOTE_HID
    else {
        char line[64] = "";
        long dx, dy, speed, ms;
        bool ok = advp_integer(params, "dx", -2000, 2000, 0, &dx) && advp_integer(params, "dy", -2000, 2000, 0, &dy)
                  && advp_integer(params, "speed", 1, 40, 10, &speed) && advp_integer(params, "ms", 1, 2000, 600, &ms);
        if (strcmp(command, "hid.release") == 0) {
            snprintf(line, sizeof(line), "reset");
        } else if (strcmp(command, "hid.key") == 0 && advp_string(params, "key", &text, 16)) {
            snprintf(line, sizeof(line), "key %s", text);
        } else if (strcmp(command, "hid.pointer") == 0 && ok && advp_string(params, "op", &text, 12)) {
            if (!strcmp(text, "home")) snprintf(line, sizeof(line), "home");
            else if (!strcmp(text, "home_down")) snprintf(line, sizeof(line), "home down");
            else if (!strcmp(text, "click")) snprintf(line, sizeof(line), "click");
            else if (!strcmp(text, "hold")) snprintf(line, sizeof(line), "press_for %ld", ms);
            else if (!strcmp(text, "move")) snprintf(line, sizeof(line), "move %ld %ld %ld", dx, dy, speed);
            else if (!strcmp(text, "flick")) snprintf(line, sizeof(line), "flick %ld %ld %ld", dx, dy, speed);
            else if (!strcmp(text, "scroll")) snprintf(line, sizeof(line), "flick 0 %ld 9", dy);
        }
        if (!line[0]) {
            result = advp_error("invalid_params", "unknown command or parameters out of range");
        } else if (advp_queue_muse_command(line, generation, request_id)) {
            return true;   // the HID worker answers when the stroke is done
        } else {
            result = advp_error("busy", "too many strokes waiting");
        }
    }
#endif
    queue_result(generation, request_id, result ? result : advp_error("unsupported", "unknown command"));
    return true;
}
