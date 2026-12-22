# The fingerprint reader maker's SDK (libs/fplib-reader-v3.jar). Its native libraries
# (jniLibs/*/libfp*.so) find these classes, fields and methods by name, so release
# shrinking must neither remove nor rename any of them.
-keep class com.fpreader.** { *; }
-dontwarn com.fpreader.**
