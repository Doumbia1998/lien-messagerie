// Configuration Firebase (valeurs publiques tirées de google-services.json).
// Vide : l'appli fonctionne sans Firebase (notifications seulement quand elle est ouverte ou réduite).
const firebaseApiKey = 'AIzaSyAm_j0M5uWM8TbOZ6LAbowYMARvfN95bvM';
const firebaseAppId = '1:30364228335:android:08f0f6b3b1ad5c1f45d91a';
const firebaseSenderId = '30364228335';
const firebaseProjectId = 'axis-free';

bool get firebaseConfigured => firebaseApiKey.isNotEmpty && firebaseAppId.isNotEmpty;
