#pragma once
#include <stdbool.h>

typedef struct ChezAccessible ChezAccessible;
typedef bool (*ChezActivate)(void *context, unsigned id);
enum ChezRole {
  CHEZ_APPLICATION,
  CHEZ_WINDOW,
  CHEZ_GROUP,
  CHEZ_BUTTON,
  CHEZ_TOGGLE,
  CHEZ_RADIO,
  CHEZ_CHECKBOX,
  CHEZ_SLIDER,
  CHEZ_METER,
  CHEZ_TAB_LIST,
  CHEZ_TAB,
  CHEZ_TAB_PANEL,
  CHEZ_LABEL,
  CHEZ_ENTRY,
  CHEZ_SPIN_BUTTON,
  CHEZ_FORM,
  CHEZ_SELECT,
  CHEZ_LIST_BOX,
  CHEZ_OPTION,
  CHEZ_COMBOBOX,
  CHEZ_DIALOG,
  CHEZ_ALERT_DIALOG,
  CHEZ_IMAGE,
  CHEZ_SEPARATOR,
  CHEZ_NOTIFICATION,
  CHEZ_TOOLBAR,
  CHEZ_LINK,
  CHEZ_TOOLTIP,
  CHEZ_MENU,
  CHEZ_MENU_ITEM,
  CHEZ_TABLE,
  CHEZ_TABLE_ROW,
  CHEZ_COLUMN_HEADER,
  CHEZ_TABLE_CELL,
  CHEZ_SCROLL_AREA,
  CHEZ_CHECK_MENU_ITEM
};

ChezAccessible *chez_node(ChezAccessible *parent, enum ChezRole role,
                          const char *name, unsigned id);
void chez_remove(ChezAccessible *parent, ChezAccessible *child);
void chez_state(ChezAccessible *node, bool enabled, bool focused, bool pressed);
void chez_expanded(ChezAccessible *node, bool expanded);
void chez_name(ChezAccessible *node, const char *name);
void chez_description(ChezAccessible *node, const char *text);
void chez_validation(ChezAccessible *node, bool required, bool invalid);
void chez_field_description(ChezAccessible *entry, ChezAccessible *description,
                            const char *message, bool link);
void chez_text(ChezAccessible *node, const char *text, int caret);
void chez_text_selection(ChezAccessible *node, int start, int end);
void chez_multiline_text(ChezAccessible *node, const char *text, int caret);
void chez_label_for(ChezAccessible *label, ChezAccessible *entry, bool link);
void chez_selected(ChezAccessible *node, bool selected);
void chez_tab_panel(ChezAccessible *tab, ChezAccessible *panel, bool link);
void chez_value(ChezAccessible *node, double min, double max, double current,
                double increment);
void chez_value_handler(void (*handler)(void *, unsigned, double));
bool chez_atspi_start(ChezAccessible *root, ChezActivate callback,
                      void *context);
void chez_atspi_dispatch(void);
void chez_atspi_stop(ChezAccessible *root);
