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

    const char *user = NULL;
    rc = pam_get_user(pamh, &user, NULL);
    if (rc != PAM_SUCCESS || !user) {
        free(method);
        return PAM_USER_UNKNOWN;
    }
    // Only prefetch for managed homes. Local accounts may need the
    // passwordless SetAtLogin conversation provided by pam_unix.
    int managed = 0;
    for (int i = 0; i < argc; ++i)
        if (strcmp(user, argv[i]) == 0)
            managed = 1;

    if (strcmp(method, "key") == 0) {
        rc = PAM_IGNORE;
    } else if (managed || strcmp(method, "password") == 0) {
        // Give pam_systemd_home the password before it can ask for the token PIN.
        const char *password = NULL;
        rc = pam_get_authtok(pamh, PAM_AUTHTOK, &password, "Password: ");
        if (rc != PAM_SUCCESS)
            rc = PAM_AUTH_ERR;
    } else {
        rc = PAM_SUCCESS;
    }
    free(method);
    return rc;
}

PAM_EXTERN int pam_sm_setcred(pam_handle_t *pamh, int flags, int argc, const char **argv) {
    // greetd establishes credentials without authenticating the greeter.
    // Follow the login branch, with no PAM_IGNORE jump during pam_setcred.
    return PAM_SUCCESS;
}
