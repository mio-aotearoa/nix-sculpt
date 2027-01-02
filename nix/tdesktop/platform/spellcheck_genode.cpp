// Native Genode / Sculpt OS spellcheck & language recognition stub (zero Enchant/Hunspell/CLD3)
#include "spellcheck/platform/platform_language.h"
#include "spellcheck/platform/platform_spellcheck.h"

namespace Platform::Language {


} // namespace Platform::Language

namespace Platform::Spellchecker {

bool IsSystemSpellchecker() { return false; }
bool CheckSpelling(const QString &) { return true; }
bool IsWordInDictionary(const QString &) { return true; }
void Init() {}
std::vector<QString> ActiveLanguages() { return {}; }
void FillSuggestionList(const QString &, std::vector<QString> *) {}
void AddWord(const QString &) {}
void RemoveWord(const QString &) {}
void IgnoreWord(const QString &) {}
void CheckSpellingText(const QString &, MisspelledWords *) {}
void UpdateLanguages(std::vector<int>) {}

} // namespace Platform::Spellchecker
