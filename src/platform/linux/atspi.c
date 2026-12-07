#include "atspi.h"
#include <atk-bridge.h>
#include <atk/atk.h>

struct ChezAccessible {
  AtkObject base;
  GPtrArray *children;
  unsigned id;
  bool enabled, focused, pressed, attached;
  bool expandable, expanded;
  bool selected;
  bool required, invalid;
};
typedef AtkObjectClass ChezAccessibleClass;
static ChezAccessible *application;
static ChezActivate activate;
static void *owner;
static void (*change_value)(void *, unsigned, double);
void chez_value_handler(void (*handler)(void *, unsigned, double)) {
  change_value = handler;
}
static void action_interface(AtkActionIface *iface);
G_DEFINE_TYPE_WITH_CODE(ChezAccessible, chez_accessible, ATK_TYPE_OBJECT,
                        G_IMPLEMENT_INTERFACE(ATK_TYPE_ACTION,
                                              action_interface))

static bool actionable(AtkObject *obj) {
  AtkRole role = atk_object_get_role(obj);
  return role == ATK_ROLE_PUSH_BUTTON || role == ATK_ROLE_TOGGLE_BUTTON ||
         role == ATK_ROLE_RADIO_BUTTON || role == ATK_ROLE_CHECK_BOX ||
         role == ATK_ROLE_PAGE_TAB || role == ATK_ROLE_COMBO_BOX ||
         role == ATK_ROLE_LIST_ITEM || role == ATK_ROLE_LINK ||
         role == ATK_ROLE_MENU_ITEM || role == ATK_ROLE_CHECK_MENU_ITEM;
}
typedef ChezAccessible ChezTable;
typedef ChezAccessibleClass ChezTableClass;
static void table_interface(AtkTableIface *iface);
G_DEFINE_TYPE_WITH_CODE(ChezTable, chez_table, chez_accessible_get_type(),
                        G_IMPLEMENT_INTERFACE(ATK_TYPE_TABLE, table_interface))
static void chez_table_class_init(ChezTableClass *klass) { (void)klass; }
static void chez_table_init(ChezTable *node) { (void)node; }

static ChezAccessible *borrow_child(ChezAccessible *parent, gint index) {
  if (!parent || index < 0 || (guint)index >= parent->children->len)
    return NULL;
  return g_ptr_array_index(parent->children, index);
}
static gint table_rows(AtkTable *table) {
  return MAX(0, (gint)((ChezTable *)table)->children->len - 1);
}
static gint table_columns(AtkTable *table) {
  ChezAccessible *headers = borrow_child((ChezTable *)table, 0);
  return headers ? (gint)headers->children->len : 0;
}
static AtkObject *table_header(AtkTable *table, gint column) {
  return (AtkObject *)borrow_child(borrow_child((ChezTable *)table, 0), column);
}
static AtkObject *table_cell(AtkTable *table, gint row, gint column) {
  if (row < 0 || row >= table_rows(table))
    return NULL;
  ChezAccessible *cell =
      borrow_child(borrow_child((ChezTable *)table, row + 1), column);
  return cell ? ATK_OBJECT(g_object_ref(cell)) : NULL;
}
static void table_interface(AtkTableIface *iface) {
  iface->get_n_rows = table_rows;
  iface->get_n_columns = table_columns;
  iface->ref_at = table_cell;
  iface->get_column_header = table_header;
}
typedef struct {
  ChezAccessible base;
  double min, max, current, increment;
} ChezRange;
typedef ChezAccessibleClass ChezRangeClass;
static void value_interface(AtkValueIface *iface);
G_DEFINE_TYPE_WITH_CODE(ChezRange, chez_range, chez_accessible_get_type(),
                        G_IMPLEMENT_INTERFACE(ATK_TYPE_VALUE, value_interface))
static void chez_range_class_init(ChezRangeClass *klass) { (void)klass; }
static void chez_range_init(ChezRange *node) { node->max = 100; }
static void value_text(AtkValue *obj, double *value, gchar **text) {
  if (value)
    *value = ((ChezRange *)obj)->current;
  if (text)
    *text = NULL;
}
static AtkRange *value_bounds(AtkValue *obj) {
  ChezRange *r = (ChezRange *)obj;
  return atk_range_new(r->min, r->max, NULL);
}
static double value_step(AtkValue *obj) {
  return ((ChezRange *)obj)->increment;
}
static void set_value(AtkValue *obj, double value) {
  ChezAccessible *node = (ChezAccessible *)obj;
  if (change_value && node->attached && node->enabled &&
      (atk_object_get_role(ATK_OBJECT(obj)) == ATK_ROLE_SLIDER ||
       atk_object_get_role(ATK_OBJECT(obj)) == ATK_ROLE_SPIN_BUTTON))
    change_value(owner, node->id, value);
}
static void value_interface(AtkValueIface *iface) {
  iface->get_value_and_text = value_text;
  iface->get_range = value_bounds;
  iface->get_increment = value_step;
  iface->set_value = set_value;
}
void chez_value(ChezAccessible *node, double min, double max, double current,
                double increment) {
  ChezRange *r = (ChezRange *)node;
  bool changed = r->current != current;
  r->min = min;
  r->max = max;
  r->current = current;
  r->increment = increment;
  if (changed) {
    g_signal_emit_by_name(node, "value-changed", current, NULL);
    g_object_notify(G_OBJECT(node), "accessible-value");
  }
}
static gint action_count(AtkAction *obj) {
  ChezAccessible *node = (ChezAccessible *)obj;
  return actionable(ATK_OBJECT(obj)) && node->enabled && node->attached ? 1 : 0;
}
typedef struct {
  ChezAccessible base;
  char *text;
  int caret;
  int selection_start, selection_end;
  bool multiline;
} ChezEntry;
typedef ChezAccessibleClass ChezEntryClass;
static void text_interface(AtkTextIface *iface);
G_DEFINE_TYPE_WITH_CODE(ChezEntry, chez_entry, chez_accessible_get_type(),
                        G_IMPLEMENT_INTERFACE(ATK_TYPE_TEXT, text_interface))
static void entry_finalize(GObject *obj) {
  g_free(((ChezEntry *)obj)->text);
  G_OBJECT_CLASS(chez_entry_parent_class)->finalize(obj);
}
static void chez_entry_class_init(ChezEntryClass *klass) {
  G_OBJECT_CLASS(klass)->finalize = entry_finalize;
}
static void chez_entry_init(ChezEntry *entry) { entry->text = g_strdup(""); }
static gint character_count(AtkText *obj) {
  return g_utf8_strlen(((ChezEntry *)obj)->text, -1);
}
static gchar *entry_text(AtkText *obj, gint start, gint end) {
  int count = character_count(obj);
  start = CLAMP(start, 0, count);
  end = end < 0 ? count : CLAMP(end, start, count);
  return g_utf8_substring(((ChezEntry *)obj)->text, start, end);
}
static gunichar entry_char(AtkText *obj, gint offset) {
  return offset >= 0 && offset < character_count(obj)
             ? g_utf8_get_char(
                   g_utf8_offset_to_pointer(((ChezEntry *)obj)->text, offset))
             : 0;
}
static gint caret_offset(AtkText *obj) { return ((ChezEntry *)obj)->caret; }
static gint selection_count(AtkText *obj) {
  ChezEntry *entry = (ChezEntry *)obj;
  return entry->selection_start != entry->selection_end ? 1 : 0;
}
static gchar *selection_text(AtkText *obj, gint index, gint *start, gint *end) {
  ChezEntry *entry = (ChezEntry *)obj;
  if (index != 0 || entry->selection_start == entry->selection_end) {
    *start = *end = entry->caret;
    return NULL;
  }
  *start = entry->selection_start;
  *end = entry->selection_end;
  return entry_text(obj, *start, *end);
}
static void text_interface(AtkTextIface *iface) {
  iface->get_n_selections = selection_count;
  iface->get_selection = selection_text;
  iface->get_text = entry_text;
  iface->get_character_count = character_count;
  iface->get_character_at_offset = entry_char;
  iface->get_caret_offset = caret_offset;
}
void chez_text(ChezAccessible *node, const char *value, int caret) {
  ChezEntry *entry = (ChezEntry *)node;
  if (strcmp(entry->text, value) != 0) {
    const char *a = entry->text, *b = value;
    int pos = 0;
    while (*a && *b && g_utf8_get_char(a) == g_utf8_get_char(b)) {
      a = g_utf8_next_char(a);
      b = g_utf8_next_char(b);
      ++pos;
    }
    const char *end_a = a + strlen(a), *end_b = b + strlen(b);
    while (end_a > a && end_b > b) {
      const char *pa = g_utf8_prev_char(end_a), *pb = g_utf8_prev_char(end_b);
      if (g_utf8_get_char(pa) != g_utf8_get_char(pb))
        break;
      end_a = pa;
      end_b = pb;
    }
    int deleted = g_utf8_pointer_to_offset(a, end_a),
        inserted = g_utf8_pointer_to_offset(b, end_b);
    if (deleted)
      g_signal_emit_by_name(node, "text-changed::delete", pos, deleted);
    g_free(entry->text);
    entry->text = g_strdup(value);
    if (inserted)
      g_signal_emit_by_name(node, "text-changed::insert", pos, inserted);
  }
  if (entry->caret != caret) {
    entry->caret = caret;
    g_signal_emit_by_name(node, "text-caret-moved", caret);
  }
}
void chez_text_selection(ChezAccessible *node, int start, int end) {
  ChezEntry *entry = (ChezEntry *)node;
  if (entry->selection_start == start && entry->selection_end == end)
    return;
  entry->selection_start = start;
  entry->selection_end = end;
  g_signal_emit_by_name(node, "text-selection-changed");
}
void chez_label_for(ChezAccessible *label, ChezAccessible *entry, bool link) {
  if (link) {
    atk_object_add_relationship(ATK_OBJECT(label), ATK_RELATION_LABEL_FOR,
                                ATK_OBJECT(entry));
    atk_object_add_relationship(ATK_OBJECT(entry), ATK_RELATION_LABELLED_BY,
                                ATK_OBJECT(label));
  } else {
    atk_object_remove_relationship(ATK_OBJECT(label), ATK_RELATION_LABEL_FOR,
                                   ATK_OBJECT(entry));
    atk_object_remove_relationship(ATK_OBJECT(entry), ATK_RELATION_LABELLED_BY,
                                   ATK_OBJECT(label));
  }
}
static const gchar *action_name(AtkAction *obj, gint i) {
  return i == 0 && action_count(obj) ? "activate" : NULL;
}
static gboolean perform(AtkAction *obj, gint i) {
  ChezAccessible *node = (ChezAccessible *)obj;
  return action_name(obj, i) && activate && node->enabled && node->attached &&
         activate(owner, node->id);
}
static void action_interface(AtkActionIface *iface) {
  iface->get_n_actions = action_count;
  iface->get_name = action_name;
  iface->do_action = perform;
}
static gint child_count(AtkObject *obj) {
  return ((ChezAccessible *)obj)->children->len;
}
static AtkObject *child_at(AtkObject *obj, gint i) {
  GPtrArray *children = ((ChezAccessible *)obj)->children;
  return i >= 0 && (guint)i < children->len ? g_object_ref(children->pdata[i])
                                            : NULL;
}
static gint index_in_parent(AtkObject *obj) {
  ChezAccessible *parent = (ChezAccessible *)atk_object_get_parent(obj);
  guint index;
  return parent && g_ptr_array_find(parent->children, obj, &index) ? (gint)index
                                                                   : -1;
}
static AtkStateSet *states(AtkObject *obj) {
  ChezAccessible *node = (ChezAccessible *)obj;
  AtkStateSet *set = atk_state_set_new();
  if (!node->attached) {
    atk_state_set_add_state(set, ATK_STATE_DEFUNCT);
    return set;
  }
  atk_state_set_add_state(set, ATK_STATE_VISIBLE);
  atk_state_set_add_state(set, ATK_STATE_SHOWING);
  if (node->enabled) {
    atk_state_set_add_state(set, ATK_STATE_ENABLED);
    atk_state_set_add_state(set, ATK_STATE_SENSITIVE);
    if (actionable(obj) || atk_object_get_role(obj) == ATK_ROLE_SLIDER ||
        atk_object_get_role(obj) == ATK_ROLE_SPIN_BUTTON ||
        atk_object_get_role(obj) == ATK_ROLE_PANEL ||
        atk_object_get_role(obj) == ATK_ROLE_SCROLL_PANE ||
        atk_object_get_role(obj) == ATK_ROLE_ENTRY)
      atk_state_set_add_state(set, ATK_STATE_FOCUSABLE);
  }
  if (node->focused)
    atk_state_set_add_state(set, ATK_STATE_FOCUSED);
  if (atk_object_get_role(obj) == ATK_ROLE_DIALOG ||
      atk_object_get_role(obj) == ATK_ROLE_ALERT)
    atk_state_set_add_state(set, ATK_STATE_MODAL);
  if (node->required)
    atk_state_set_add_state(set, ATK_STATE_REQUIRED);
  if (node->invalid)
    atk_state_set_add_state(set, ATK_STATE_INVALID_ENTRY);
  if (G_TYPE_CHECK_INSTANCE_TYPE(obj, chez_entry_get_type())) {
    atk_state_set_add_state(set, ((ChezEntry *)node)->multiline
                                     ? ATK_STATE_MULTI_LINE
                                     : ATK_STATE_SINGLE_LINE);
    atk_state_set_add_state(set, ATK_STATE_EDITABLE);
  }
  if (node->expandable)
    atk_state_set_add_state(set, ATK_STATE_EXPANDABLE);
  if (node->expanded)
    atk_state_set_add_state(set, ATK_STATE_EXPANDED);
  if (atk_object_get_role(obj) == ATK_ROLE_PAGE_TAB ||
      atk_object_get_role(obj) == ATK_ROLE_LIST_ITEM)
    atk_state_set_add_state(set, ATK_STATE_SELECTABLE);
  if (node->selected)
    atk_state_set_add_state(set, ATK_STATE_SELECTED);
  if (actionable(obj) && atk_object_get_role(obj) != ATK_ROLE_PUSH_BUTTON &&
      atk_object_get_role(obj) != ATK_ROLE_PAGE_TAB &&
      atk_object_get_role(obj) != ATK_ROLE_COMBO_BOX &&
      atk_object_get_role(obj) != ATK_ROLE_LIST_ITEM &&
      atk_object_get_role(obj) != ATK_ROLE_LINK &&
      atk_object_get_role(obj) != ATK_ROLE_MENU_ITEM)
    atk_state_set_add_state(set, ATK_STATE_CHECKABLE);
  if (node->pressed)
    atk_state_set_add_state(set, ATK_STATE_CHECKED);
  return set;
}
static void finalize(GObject *obj) {
  g_ptr_array_unref(((ChezAccessible *)obj)->children);
  G_OBJECT_CLASS(chez_accessible_parent_class)->finalize(obj);
}
static void chez_accessible_class_init(ChezAccessibleClass *klass) {
  klass->get_n_children = child_count;
  klass->ref_child = child_at;
  klass->get_index_in_parent = index_in_parent;
  klass->ref_state_set = states;
  G_OBJECT_CLASS(klass)->finalize = finalize;
}
static void chez_accessible_init(ChezAccessible *node) {
  node->children = g_ptr_array_new_with_free_func(g_object_unref);
  node->enabled = node->attached = true;
}
ChezAccessible *chez_node(ChezAccessible *parent, enum ChezRole role,
                          const char *name, unsigned id) {
  static const AtkRole roles[] = {
      ATK_ROLE_APPLICATION,   ATK_ROLE_FRAME,         ATK_ROLE_GROUPING,
      ATK_ROLE_PUSH_BUTTON,   ATK_ROLE_TOGGLE_BUTTON, ATK_ROLE_RADIO_BUTTON,
      ATK_ROLE_CHECK_BOX,     ATK_ROLE_SLIDER,        ATK_ROLE_LEVEL_BAR,
      ATK_ROLE_PAGE_TAB_LIST, ATK_ROLE_PAGE_TAB,      ATK_ROLE_PANEL,
      ATK_ROLE_LABEL,         ATK_ROLE_ENTRY,         ATK_ROLE_SPIN_BUTTON,
      ATK_ROLE_FORM,          ATK_ROLE_COMBO_BOX,     ATK_ROLE_LIST_BOX,
      ATK_ROLE_LIST_ITEM,     ATK_ROLE_COMBO_BOX,     ATK_ROLE_DIALOG,
      ATK_ROLE_ALERT,         ATK_ROLE_IMAGE,         ATK_ROLE_SEPARATOR,
      ATK_ROLE_NOTIFICATION,  ATK_ROLE_TOOL_BAR,      ATK_ROLE_LINK,
      ATK_ROLE_TOOL_TIP,      ATK_ROLE_MENU,          ATK_ROLE_MENU_ITEM,
      ATK_ROLE_TABLE,         ATK_ROLE_TABLE_ROW,     ATK_ROLE_COLUMN_HEADER,
      ATK_ROLE_TABLE_CELL,    ATK_ROLE_SCROLL_PANE,   ATK_ROLE_CHECK_MENU_ITEM};
  ChezAccessible *node = g_object_new(
      role == CHEZ_SLIDER || role == CHEZ_METER || role == CHEZ_SPIN_BUTTON
          ? chez_range_get_type()
      : role == CHEZ_ENTRY || role == CHEZ_COMBOBOX ? chez_entry_get_type()
      : role == CHEZ_TABLE                          ? chez_table_get_type()
                           : chez_accessible_get_type(),
      NULL);
  node->id = id;
  atk_object_initialize(ATK_OBJECT(node), NULL);
  atk_object_set_role(ATK_OBJECT(node), roles[role]);
  atk_object_set_name(ATK_OBJECT(node), name);
  if (parent) {
    atk_object_set_parent(ATK_OBJECT(node), ATK_OBJECT(parent));
    g_ptr_array_add(parent->children, node);
    g_signal_emit_by_name(parent, "children-changed::add",
                          parent->children->len - 1, node);
  }
  return node;
}
void chez_remove(ChezAccessible *parent, ChezAccessible *node) {
  while (node->children->len)
    chez_remove(node,
                g_ptr_array_index(node->children, node->children->len - 1));
  gint index = index_in_parent(ATK_OBJECT(node));
  if (index < 0)
    return;
  g_ptr_array_steal_index(parent->children, index);
  node->attached = false;
  g_signal_emit_by_name(parent, "children-changed::remove", index, node);
  atk_object_set_parent(ATK_OBJECT(node), NULL);
  atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_DEFUNCT, TRUE);
  g_object_unref(node);
}
void chez_state(ChezAccessible *node, bool enabled, bool focused,
                bool pressed) {
  if (node->enabled != enabled) {
    node->enabled = enabled;
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_ENABLED,
                                   enabled);
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_SENSITIVE,
                                   enabled);
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_FOCUSABLE,
                                   enabled && actionable(ATK_OBJECT(node)));
  }
  if (node->focused != focused) {
    node->focused = focused;
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_FOCUSED,
                                   focused);
  }
  if (node->pressed != pressed) {
    node->pressed = pressed;
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_CHECKED,
                                   pressed);
  }
}
void chez_expanded(ChezAccessible *node, bool expanded) {
  node->expandable = true;
  if (node->expanded != expanded) {
    node->expanded = expanded;
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_EXPANDED,
                                   expanded);
  }
}
static AtkObject *get_root(void) { return ATK_OBJECT(application); }
void chez_name(ChezAccessible *node, const char *name) {
  if (g_strcmp0(atk_object_get_name(ATK_OBJECT(node)), name) != 0)
    atk_object_set_name(ATK_OBJECT(node), name);
}
void chez_description(ChezAccessible *node, const char *text) {
  if (g_strcmp0(atk_object_get_description(ATK_OBJECT(node)), text) != 0)
    atk_object_set_description(ATK_OBJECT(node), text);
}
void chez_validation(ChezAccessible *node, bool required, bool invalid) {
  if (node->required != required) {
    node->required = required;
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_REQUIRED,
                                   required);
  }
  if (node->invalid != invalid) {
    node->invalid = invalid;
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_INVALID_ENTRY,
                                   invalid);
  }
}
void chez_field_description(ChezAccessible *entry, ChezAccessible *description,
                            const char *message, bool link) {
  if (link && !atk_object_get_description(ATK_OBJECT(entry))) {
    atk_object_add_relationship(ATK_OBJECT(entry), ATK_RELATION_DESCRIBED_BY,
                                ATK_OBJECT(description));
  } else if (!link) {
    atk_object_remove_relationship(ATK_OBJECT(entry), ATK_RELATION_DESCRIBED_BY,
                                   ATK_OBJECT(description));
    return;
  }
  if (g_strcmp0(atk_object_get_name(ATK_OBJECT(description)), message) != 0)
    atk_object_set_name(ATK_OBJECT(description), message);
  if (g_strcmp0(atk_object_get_description(ATK_OBJECT(entry)), message) != 0)
    atk_object_set_description(ATK_OBJECT(entry), message);
}
void chez_multiline_text(ChezAccessible *node, const char *value, int caret) {
  ChezEntry *entry = (ChezEntry *)node;
  if (!entry->multiline) {
    entry->multiline = true;
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_SINGLE_LINE,
                                   false);
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_MULTI_LINE,
                                   true);
  }
  chez_text(node, value, caret);
}
void chez_selected(ChezAccessible *node, bool selected) {
  if (node->selected != selected) {
    node->selected = selected;
    atk_object_notify_state_change(ATK_OBJECT(node), ATK_STATE_SELECTED,
                                   selected);
  }
}
void chez_tab_panel(ChezAccessible *tab, ChezAccessible *panel, bool link) {
  if (link) {
    atk_object_add_relationship(ATK_OBJECT(tab), ATK_RELATION_CONTROLLER_FOR,
                                ATK_OBJECT(panel));
    atk_object_add_relationship(ATK_OBJECT(panel), ATK_RELATION_LABELLED_BY,
                                ATK_OBJECT(tab));
  } else {
    atk_object_remove_relationship(ATK_OBJECT(tab), ATK_RELATION_CONTROLLER_FOR,
                                   ATK_OBJECT(panel));
    atk_object_remove_relationship(ATK_OBJECT(panel), ATK_RELATION_LABELLED_BY,
                                   ATK_OBJECT(tab));
  }
}
static const gchar *toolkit(void) { return "ChezUI"; }
static const gchar *version(void) { return "0.1"; }
bool chez_atspi_start(ChezAccessible *root, ChezActivate callback,
                      void *context) {
  application = root;
  activate = callback;
  owner = context;
  AtkUtilClass *util = g_type_class_ref(ATK_TYPE_UTIL);
  util->get_root = get_root;
  util->get_toolkit_name = toolkit;
  util->get_toolkit_version = version;
  return atk_bridge_adaptor_init(NULL, NULL) == 0;
}
void chez_atspi_dispatch(void) {
  for (int i = 0; i < 32 && g_main_context_iteration(NULL, FALSE); ++i) {
  }
}
void chez_atspi_stop(ChezAccessible *root) {
  activate = NULL;
  change_value = NULL;
  atk_bridge_adaptor_cleanup();
  application = NULL;
  g_object_unref(root);
}
