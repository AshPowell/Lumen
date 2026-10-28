#include <stdbool.h>
#include <stddef.h>

void *lumen_open(const char *path, char **error);
void *lumen_refresh(const void *index, char **error);
void *lumen_query(const void *index, const char *config, char **error);
char *lumen_summary(const void *results);
char *lumen_minimap_samples(const void *results, size_t count);
double lumen_minimap_fraction(const void *results, size_t row);
size_t lumen_minimap_row(const void *results, double fraction);
char *lumen_highlight_text(const void *results, const char *text);
void *lumen_create_highlighter(const char *config, char **error);
char *lumen_highlighter_text(const void *highlighter, const char *text);
void lumen_free_highlighter(void *highlighter);
char *lumen_row(const void *results, size_t row, bool detail);
void lumen_free_index(void *index);
void lumen_free_results(void *results);
void lumen_free_string(char *value);
