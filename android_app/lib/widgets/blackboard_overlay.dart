import 'package:flutter/material.dart';

class BlackboardOverlay extends StatelessWidget {
  final Map<String, dynamic> data;
  final VoidCallback onClose;

  const BlackboardOverlay({super.key, required this.data, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final title = (data['title'] ?? 'Study Topic').toString();
    final summary = (data['summary'] ?? '').toString();
    final equations = (data['equations'] as List?)?.map((e) => e.toString()).toList() ?? [];
    final steps = (data['steps'] as List?) ?? [];

    return Positioned(
      top: 56,
      left: 14,
      right: 14,
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.52),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF0B2C20), Color(0xFF061C14)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF6B4423), width: 4),
          boxShadow: const [BoxShadow(color: Colors.black87, blurRadius: 24)],
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '🧑‍🏫 $title',
                      style: const TextStyle(
                        color: Color(0xFFFDE68A),
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: onClose,
                  ),
                ],
              ),
              if (summary.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(summary, style: const TextStyle(color: Color(0xFFD1FAE5), fontSize: 14)),
                ),
              for (final eq in equations)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(8),
                    border: const Border(left: BorderSide(color: Color(0xFF38BDF8), width: 3)),
                  ),
                  child: Text(
                    eq,
                    style: const TextStyle(color: Color(0xFFBAE6FD), fontFamily: 'monospace'),
                  ),
                ),
              for (final s in steps)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    'Step ${s['step_number'] ?? ''}: ${s['heading'] ?? ''} — ${s['explanation'] ?? ''}',
                    style: const TextStyle(color: Color(0xFFECFDF5), fontSize: 13.5),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
