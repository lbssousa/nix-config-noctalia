// Only select the PAM stack. Authentication always happens in the selected stack.
#include <security/pam_modules.h>
#include <security/pam_ext.h>
#include <stdlib.h>
#include <string.h>

PAM_EXTERN int pam_sm_authenticate(pam_handle_t *pamh, int flags, int argc, const char **argv) {
    char *method = NULL;
    int rc = pam_prompt(pamh, PAM_PROMPT_ECHO_ON, &method, "Noctalia unlock method");
    if (rc != PAM_SUCCESS || !method)
        return PAM_CONV_ERR;

    if (strcmp(method, "key") == 0) {
        rc = PAM_SUCCESS;
    } else if (strcmp(method, "password") == 0) {
        // Give pam_systemd_home the password before it can ask for the token PIN.
        const char *password = NULL;
        rc = pam_get_authtok(pamh, PAM_AUTHTOK, &password, "Password: ");
        if (rc == PAM_SUCCESS)
            rc = PAM_IGNORE;
    } else {
        rc = PAM_IGNORE;
    }
    free(method);
    return rc;
}

PAM_EXTERN int pam_sm_setcred(pam_handle_t *pamh, int flags, int argc, const char **argv) {
    return PAM_IGNORE;
}
