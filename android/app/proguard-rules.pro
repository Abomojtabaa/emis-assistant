# ============================================================
# R8 / ML Kit keep rules
# ============================================================

# Google ML Kit
-keep class com.google.mlkit.** { *; }

# ML Kit internal vision classes
-keep class com.google.android.gms.internal.mlkit_vision_** { *; }

# Android On-Device Machine Learning
-keep class com.google.android.odml.** { *; }

# Keep annotations and generic signatures used by ML Kit
-keepattributes *Annotation*
-keepattributes Signature

# Keep source line information to make release stack traces
# easier to diagnose if a runtime exception remains.
-keepattributes SourceFile,LineNumberTable

# NFC identity document reader: preserve reflective JCA provider algorithms
# and SCUBA/JMRTD internals in release builds.
-keep class org.bouncycastle.** { *; }
-keep class org.jmrtd.** { *; }
-keep class net.sf.scuba.** { *; }

# BouncyCastle contains optional desktop Java LDAP certificate/CRL stores.
# Android has no JNDI. The local NFC reader does not invoke those LDAP stores.
# Suppress only the missing JNDI types reported by the secureRelease R8 build.
-dontwarn javax.naming.NamingEnumeration
-dontwarn javax.naming.NamingException
-dontwarn javax.naming.directory.Attribute
-dontwarn javax.naming.directory.Attributes
-dontwarn javax.naming.directory.DirContext
-dontwarn javax.naming.directory.InitialDirContext
-dontwarn javax.naming.directory.SearchControls
-dontwarn javax.naming.directory.SearchResult
