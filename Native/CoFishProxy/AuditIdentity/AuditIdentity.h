#include <bsm/libbsm.h>
#include <string.h>

// Use the public token accessor rather than depending on opaque tuple layout.
static inline uid_t CoFishAuditEffectiveUser(const void *bytes, size_t length) {
    if (length != sizeof(audit_token_t)) return (uid_t)-1;
    audit_token_t token;
    memcpy(&token, bytes, sizeof(token));
    return audit_token_to_euid(token);
}
