import 'dart:async';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final isDark = prefs.getBool('isDarkMode') ?? false;
  runApp(MyApp(isDarkMode: isDark));
}

// ---------- MODELS ----------
enum Priority { low, medium, high }

extension PriorityExt on Priority {
  String get label => ['Low', 'Medium', 'High'][index];
  int get value => index + 1;
  static Priority fromInt(int i) => Priority.values[i - 1];
}

class Task {
  int? id;
  String name;
  bool done;
  Priority priority;
  int createdAt;

  Task({
    this.id,
    required this.name,
    this.done = false,
    this.priority = Priority.medium,
    int? createdAt,
  }) : createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'done': done ? 1 : 0,
        'priority': priority.value,
        'createdAt': createdAt,
      };

  static Task fromMap(Map<String, dynamic> m) => Task(
        id: m['id'] as int?,
        name: m['name'],
        done: m['done'] == 1,
        priority: PriorityExt.fromInt(m['priority']),
        createdAt: m['createdAt'],
      );
}

// ---------- DATABASE ----------
class TasksDB {
  static final TasksDB instance = TasksDB._init();
  static Database? _db;
  TasksDB._init();

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    final path = p.join(dir.path, 'tasks.db');
    _db = await openDatabase(path, version: 1, onCreate: _createDB);
    return _db!;
  }

  Future _createDB(Database db, int version) async {
    await db.execute('''
    CREATE TABLE tasks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      done INTEGER NOT NULL,
      priority INTEGER NOT NULL,
      createdAt INTEGER NOT NULL
    )
    ''');
  }

  Future<List<Task>> readAll() async {
    final db = await database;
    final res = await db.query('tasks', orderBy: 'priority DESC, done ASC, createdAt ASC');
    return res.map((e) => Task.fromMap(e)).toList();
  }

  Future<Task> create(Task t) async {
    final db = await database;
    t.id = await db.insert('tasks', t.toMap());
    return t;
  }

  Future<int> update(Task t) async {
    final db = await database;
    return db.update('tasks', t.toMap(), where: 'id=?', whereArgs: [t.id]);
  }

  Future<int> delete(int id) async {
    final db = await database;
    return db.delete('tasks', where: 'id=?', whereArgs: [id]);
  }

  Future<int> clearCompleted() async {
    final db = await database;
    return db.delete('tasks', where: 'done=?', whereArgs: [1]);
  }
}

// ---------- APP ----------
class MyApp extends StatefulWidget {
  final bool isDarkMode;
  const MyApp({super.key, required this.isDarkMode});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late bool _isDarkMode;
  @override
  void initState() {
    super.initState();
    _isDarkMode = widget.isDarkMode;
  }

  void toggleTheme(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    setState(() => _isDarkMode = v);
    await prefs.setBool('isDarkMode', v);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CW3 Task Manager',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        useMaterial3: true,
        brightness: Brightness.dark,
      ),
      themeMode: _isDarkMode ? ThemeMode.dark : ThemeMode.light,
      home: HomeScreen(isDarkMode: _isDarkMode, onToggleTheme: toggleTheme),
    );
  }
}

// ---------- HOME SCREEN ----------
class HomeScreen extends StatefulWidget {
  final bool isDarkMode;
  final Function(bool) onToggleTheme;
  const HomeScreen({super.key, required this.isDarkMode, required this.onToggleTheme});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<Task> _tasks = [];
  bool _loading = true;
  final GlobalKey<AnimatedListState> _listKey = GlobalKey<AnimatedListState>();

  @override
  void initState() {
    super.initState();
    _loadTasks();
  }

  Future<void> _loadTasks() async {
    setState(() => _loading = true);
    await Future.delayed(const Duration(milliseconds: 200));
    final data = await TasksDB.instance.readAll();
    setState(() {
      _tasks = data;
      _loading = false;
    });
  }

  Future<void> _addOrEdit({Task? t}) async {
    final res = await showAddEditSheet(context: context, existing: t);
    if (res == null) return;
    if (t == null) {
      final newTask = await TasksDB.instance.create(Task(name: res.name, priority: res.priority));
      setState(() {
        _tasks.add(newTask);
        _listKey.currentState?.insertItem(_tasks.length - 1);
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Task added')));
    } else {
      t.name = res.name;
      t.priority = res.priority;
      await TasksDB.instance.update(t);
      await _loadTasks();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Task updated')));
    }
  }

  Future<void> _toggleDone(Task t) async {
    t.done = !t.done;
    await TasksDB.instance.update(t);
    await _loadTasks();
  }

  Future<void> _delete(Task t) async {
    if (t.id == null) return;
    final index = _tasks.indexOf(t);
    if (index == -1) return;

    await TasksDB.instance.delete(t.id!);
    final removed = _tasks.removeAt(index);

    _listKey.currentState?.removeItem(
      index,
      (context, animation) => _buildAnimatedTile(removed, animation),
      duration: const Duration(milliseconds: 350),
    );

    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Task deleted')));
  }

  Future<void> _clearDone() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Clear completed tasks?'),
        content: const Text('This will permanently remove all completed tasks.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Clear')),
        ],
      ),
    );
    if (ok == true) {
      await TasksDB.instance.clearCompleted();
      await _loadTasks();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Completed tasks cleared')));
    }
  }

  Widget _buildAnimatedTile(Task t, Animation<double> animation) {
    return SizeTransition(
      sizeFactor: animation,
      child: TaskCard(
        task: t,
        onToggle: () => _toggleDone(t),
        onEdit: () => _addOrEdit(t: t),
        onDelete: () => _delete(t),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Task Manager'),
        actions: [
          IconButton(onPressed: () => _loadTasks(), icon: const Icon(Icons.refresh)),
          IconButton(onPressed: _clearDone, tooltip: 'Clear completed tasks', icon: const Icon(Icons.delete_sweep)),
          Row(children: [
            const Icon(Icons.light_mode, size: 18),
            Switch.adaptive(value: widget.isDarkMode, onChanged: (v) => widget.onToggleTheme(v)),
            const Icon(Icons.dark_mode, size: 18),
          ]),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _tasks.isEmpty
                ? const EmptyStateWidget()
                : RefreshIndicator(
                    onRefresh: _loadTasks,
                    child: AnimatedList(
                      key: _listKey,
                      initialItemCount: _tasks.length,
                      padding: const EdgeInsets.all(12),
                      itemBuilder: (context, index, animation) {
                        if (index < 0 || index >= _tasks.length) return const SizedBox.shrink();
                        final t = _tasks[index];
                        return _buildAnimatedTile(t, animation);
                      },
                    ),
                  ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _addOrEdit(),
        child: const Icon(Icons.add),
      ),
    );
  }
}

// ---------- TASK CARD ----------
class TaskCard extends StatelessWidget {
  final Task task;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  const TaskCard({
    super.key,
    required this.task,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  Color _color(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    switch (task.priority) {
      case Priority.high:
        return cs.error;
      case Priority.medium:
        return cs.primary;
      case Priority.low:
      default:
        return cs.tertiary ?? cs.primaryContainer;
    }
  }

  String _format(int t) {
    return DateFormat('MMM d, HH:mm').format(DateTime.fromMillisecondsSinceEpoch(t));
  }

  @override
  Widget build(BuildContext context) {
    final color = _color(context);
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      elevation: 1,
      child: ListTile(
        leading: Checkbox(value: task.done, onChanged: (_) => onToggle()),
        title: Text(
          task.name,
          style: TextStyle(decoration: task.done ? TextDecoration.lineThrough : null),
        ),
        subtitle: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: color.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(task.priority.label, style: const TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 8),
            Text(_format(task.createdAt), style: const TextStyle(fontSize: 12)),
          ],
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (v) {
            if (v == 'edit') onEdit();
            if (v == 'delete') onDelete();
          },
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'edit', child: Text('Edit')),
            const PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}

// ---------- ADD / EDIT SHEET ----------
class AddEditResult {
  final String name;
  final Priority priority;
  AddEditResult(this.name, this.priority);
}

Future<AddEditResult?> showAddEditSheet({
  required BuildContext context,
  Task? existing,
}) {
  final nameCtrl = TextEditingController(text: existing?.name ?? '');
  Priority selected = existing?.priority ?? Priority.medium;

  return showModalBottomSheet<AddEditResult>(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 16,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: Colors.grey[400], borderRadius: BorderRadius.circular(4)),
              ),
            ),
            const SizedBox(height: 16),
            Text(existing == null ? 'Add Task' : 'Edit Task', style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Task name', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 16),
            Text('Priority', style: Theme.of(ctx).textTheme.titleSmall),
            const SizedBox(height: 8),
            SegmentedButton<Priority>(
              segments: const [
                ButtonSegment(value: Priority.low, label: Text('Low'), icon: Icon(Icons.arrow_downward)),
                ButtonSegment(value: Priority.medium, label: Text('Medium'), icon: Icon(Icons.horizontal_rule)),
                ButtonSegment(value: Priority.high, label: Text('High'), icon: Icon(Icons.arrow_upward)),
              ],
              selected: {selected},
              onSelectionChanged: (set) => setState(() => selected = set.first),
              showSelectedIcon: false,
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: Icon(existing == null ? Icons.add : Icons.save),
                label: Text(existing == null ? 'Add Task' : 'Save Changes'),
                onPressed: () {
                  final txt = nameCtrl.text.trim();
                  if (txt.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please enter a task name')),
                    );
                    return;
                  }
                  Navigator.pop(ctx, AddEditResult(txt, selected));
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// ---------- EMPTY STATE ----------
class EmptyStateWidget extends StatelessWidget {
  const EmptyStateWidget({super.key});
  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.task_alt_outlined, size: 80, color: Colors.grey),
            const SizedBox(height: 12),
            Text('No tasks yet', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('Tap + to add your first task',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.grey)),
          ],
        ),
      );
}
