# Métodos chamados pelo JavaScript das páginas (WebFiles.Bridge).
-keepattributes RuntimeVisibleAnnotations
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
