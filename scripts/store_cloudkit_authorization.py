"""Apple profile authorization and concrete signed iCloud service checks.

Apple TN2415 documents a scalar "*" in the profile's iCloud services field.
Accept that form only for profile authorization, not for signed entitlements.
"""
def permits_cloudkit(services):
    return services == "*" or (isinstance(services, list) and "CloudKit" in services)

def claims_cloudkit(services):
    return isinstance(services, list) and "CloudKit" in services and "*" not in services
