================================================================================
 SOLVIS Offline CD Deployment Kit (v1.0.17)
 Target Server: 192.165.1.180
 Packaging Date: 2026-12-01 08:53:05
================================================================================

[ENGLISH INSTRUCTIONS]
This CD contains the offline deployment package for the SOLVIS Hospital Asset System.

HOW TO DEPLOY FROM THE OFFLINE WINDOWS PC:
1. Insert this CD into the offline Windows PC (or copy this folder to Desktop).
2. Ensure the offline PC is connected to the hospital network where 192.165.1.180 is reachable.
3. (Optional) Run 'test-server-connection.bat' to verify connectivity to 192.165.1.180.
4. Deployment Options:
   - OPTION A (Recommended - 1 Click):
     Double-click 'deploy-to-server.bat'.
     It automatically detects PowerShell 7 (pwsh.exe) or Windows PowerShell, bypasses execution policy,
     runs the full deployment, and keeps the window open so you can view the complete log!
   - OPTION B (Inside PowerShell 7 Terminal):
     Open PowerShell 7 (pwsh), navigate to this folder, and run:
     .\deploy-to-server.ps1
5. The automated script will:
   - Connect to server 192.165.1.180 via OpenSSH/SCP.
   - Backup existing server configurations (appsettings.json) and database.
   - Copy and replace the new application files into /var/www/solvis/.
   - Restart the solvis systemd service and reload nginx.
   - Run a health check and confirm the portal is live.
6. Open your browser and navigate to:
   http://192.165.1.180  or  https://solvis.local
7. Login credentials:
   - Username: admin (or abbas)
   - Password: Admin@123
   (Or click 'Sign In with Windows Domain (Auto-Login)' for instant SSO)

--------------------------------------------------------------------------------
[تعليمات باللغة العربية]
تحتوي هذه الاسطوانة (CD) على حزمة الترقية والنشر غير المتصلة (Offline) لنظام SOLVIS.

طريقة التثبيت من جهاز الويندوز غير المتصل (Offline Windows PC):
1. أدخل الأسطوانة (CD) في محرك الأقراص أو انسخ محتويات المجلد إلى سطح المكتب.
2. تأكد من اتصال جهاز الويندوز بالشبكة الداخلية الموجود بها الخادم (192.165.1.180).
3. (اختياري) شغّل 'test-server-connection.bat' للتأكد من وصول الشبكة للخادم 192.165.1.180.
4. خيارات التشغيل:
   - الخيار الأول (الأسهل بنقرة واحدة):
     اضغط مرتين على 'deploy-to-server.bat'.
     سيقوم السكربت تلقائياً باكتشاف وتشغيل PowerShell 7 الجديد (pwsh.exe)، وتجاوز سياسة الأمان،
     وإبقاء النافذة مفتوحة أمامك بشكل دائم لمتابعة التقرير دون أن تغلق تلقائياً.
   - الخيار الثاني (مباشرة عبر سطر أوامر PowerShell 7):
     افتح نافذة PowerShell 7 (pwsh) وانتقل لمجلد الأسطوانة ثم نفذ:
     .\deploy-to-server.ps1
5. سيقوم السكربت تلقائياً بـ:
   - الاتصال بالخادم 192.165.1.180.
   - أخذ نسخة احتياطية من إعدادات الخادم وقاعدة البيانات (appsettings.json).
   - نسخ واستبدال كافة ملفات النظام في المسار /var/www/solvis/.
   - إعادة تشغيل خدمة solvis وخدمة nginx.
   - فحص استجابة النظام وتأكيد نجاح الترقية.
6. افتح المتصفح وتأكد من فتح الرابط:
   http://192.165.1.180  أو  https://solvis.local
7. بيانات تسجيل الدخول:
   - اسم المستخدم: admin (أو abbas)
   - كلمة المرور: Admin@123
   (أو اضغط زر 'الدخول التلقائي بحساب ويندوز (SSO)' للدخول الفوري)
================================================================================
