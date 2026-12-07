import 'package:flutter/material.dart';

import '../i18n.dart';
import '../screens/files/tasks.dart';
import '../theme.dart';

/// Faixa com a tarefa em andamento: nome, %, tamanho, velocidade e cancelar.
class TaskBanner extends StatelessWidget {
  final FileTasks tasks;
  final VoidCallback? onOpen;
  final bool Function(FileTask t)? where; // mostra só estas tarefas
  const TaskBanner({super.key, required this.tasks, this.onOpen, this.where});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tasks,
      builder: (context, _) {
        final running = tasks.tasks.where((t) => !t.done && (where?.call(t) ?? true)).toList();
        return AnimatedSize(
          duration: const Duration(milliseconds: 200),
          child: running.isEmpty
              ? const SizedBox(width: double.infinity)
              : Material(
                  color: CleiColors.accent.withValues(alpha: 0.08),
                  child: InkWell(
                    onTap: onOpen,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
                      child: Row(children: [
                        Icon(Icons.downloading_rounded, color: CleiColors.accent, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(
                                child: Text(
                                  running.first.title + (running.length > 1 ? '  (+${running.length - 1})' : ''),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: CleiColors.text),
                                ),
                              ),
                              Text(running.first.percentText,
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.accent)),
                            ]),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(value: running.first.progress, minHeight: 5),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              [running.first.detail, running.first.bytesText].where((x) => x.isNotEmpty).join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: CleiColors.muted),
                            ),
                          ]),
                        ),
                        if (running.first.canCancel)
                          IconButton(
                            icon: Icon(Icons.close_rounded, color: CleiColors.muted),
                            tooltip: tr('Cancelar'),
                            onPressed: () => tasks.cancel(running.first),
                          )
                        else
                          const SizedBox(width: 12),
                      ]),
                    ),
                  ),
                ),
        );
      },
    );
  }
}
