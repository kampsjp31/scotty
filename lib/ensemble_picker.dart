import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const maxLogoText = 400000;
const maxLogoFileBytes = 8 * 1024 * 1024;
bool validLogo(String? data) => data != null &&
    data.length <= maxLogoText && data.startsWith('iVBORw0KGgo');

Future<Map<String,String>> readEnsembleLogos(SupabaseClient db) async {
  // Logos are optional. The music library still works if the migration or
  // connection is unavailable; the backend only returns authorized rows.
  try {
    final rows = await db.from('ensemble_logos').select('ensemble_id,png_base64');
    return {for(final row in rows)
      if(validLogo(row['png_base64'] as String?))
        row['ensemble_id'] as String: row['png_base64'] as String};
  } catch (_) { return {}; }
}

String? chooseEnsemble(List<Map<String,dynamic>> rows, String? preferred) =>
    rows.any((r)=>r['id']==preferred) ? preferred :
    rows.isEmpty ? null : rows.first['id'] as String;

Future<File> _selectionFile(String account) async =>
    File('${(await getApplicationDocumentsDirectory()).path}/scotty-ensemble-$account.txt');
Future<String?> readSelectedEnsemble(String account) async {
  try { return await (await _selectionFile(account)).readAsString(); } catch (_) { return null; }
}
Future<File> _ensembleViewFile(String account) async =>
    File('${(await getApplicationDocumentsDirectory()).path}/scotty-ensemble-view-$account.txt');
Future<bool> readEnsembleGrid(String account) async {
  try { return await (await _ensembleViewFile(account)).readAsString()!='list'; } catch (_) { return true; }
}
Future<void> saveEnsembleGrid(String account,bool grid) async {
  try { await (await _ensembleViewFile(account)).writeAsString(grid?'grid':'list'); } catch (_) {}
}
Future<void> saveSelectedEnsemble(String account,String id) async {
  try { await (await _selectionFile(account)).writeAsString(id,flush:true); } catch (_) {}
}

/// Store only a small, square, transparent PNG, not the original image or its metadata.
Future<String> normalizeEnsembleLogo(Uint8List bytes) async {
  if(bytes.isEmpty || bytes.length > maxLogoFileBytes) {
    throw const FormatException('Choose a PNG or JPEG under 8 MB.');
  }
  final buffer=await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? source, result;
  try {
    descriptor=await ui.ImageDescriptor.encoded(buffer);
    if(descriptor.width>8000 || descriptor.height>8000 ||
        descriptor.width*descriptor.height>32000000) {
      throw const FormatException('Image too large. Choose a smaller logo.');
    }
    final scale=256 / (descriptor.width>descriptor.height?descriptor.width:descriptor.height);
    final w=(descriptor.width*scale).round().clamp(1,256).toInt();
    final h=(descriptor.height*scale).round().clamp(1,256).toInt();
    codec=await descriptor.instantiateCodec(targetWidth:w,targetHeight:h);
    source=(await codec.getNextFrame()).image;
    final recorder=ui.PictureRecorder();
    final canvas=Canvas(recorder);
    canvas.drawImage(source,Offset((256-source.width)/2,(256-source.height)/2),Paint());
    final picture=recorder.endRecording();
    try { result=await picture.toImage(256,256); } finally { picture.dispose(); }
    final png=await result.toByteData(format:ui.ImageByteFormat.png);
    if(png==null)throw const FormatException('Could not prepare logo.');
    final encoded=base64Encode(png.buffer.asUint8List(png.offsetInBytes,png.lengthInBytes));
    if(!validLogo(encoded))throw const FormatException('Logo is too large.');
    return encoded;
  } finally {
    result?.dispose();source?.dispose();codec?.dispose();descriptor?.dispose();buffer.dispose();
  }
}

class EnsembleLogo extends StatelessWidget {
  final String name;
  final String? data;
  final double size;
  const EnsembleLogo({super.key,required this.name,this.data,this.size=64});
  @override Widget build(BuildContext context) {
    final colors=Theme.of(context).colorScheme;
    final initials=name.trim().split(RegExp(r'\s+')).where((w)=>w.isNotEmpty)
      .take(2).map((w)=>String.fromCharCode(w.runes.first).toUpperCase()).join();
    final fallback=Center(child:Text(initials.isEmpty?'♪':initials,
      style:TextStyle(fontWeight:FontWeight.w800,fontSize:size*.32,color:colors.onSecondaryContainer)));
    Widget content=fallback;
    if(validLogo(data)) {
      try { content=Image.memory(base64Decode(data!),fit:BoxFit.contain,cacheWidth:256,
          errorBuilder:(_,_,_)=>fallback); } catch (_) {}
    }
    return Container(width:size,height:size,clipBehavior:Clip.antiAlias,
      decoration:BoxDecoration(color:colors.secondaryContainer,borderRadius:BorderRadius.circular(16)),
      child:content);
  }
}

class EnsemblePicker extends StatelessWidget {
  final List<Map<String,dynamic>> ensembles;
  final Map<String,String> logos;
  final String? selected;
  final bool grid;
  final ValueChanged<String>? onSelect;
  final ValueChanged<bool> onLayout;
  const EnsemblePicker({super.key,required this.ensembles,required this.logos,
    required this.selected,required this.grid,required this.onSelect,required this.onLayout});
  @override Widget build(BuildContext context) {
    final current=ensembles.where((e)=>e['id']==selected).firstOrNull;
    if(current==null)return const SizedBox.shrink();
    final colors=Theme.of(context).colorScheme;
    final other=ensembles.where((e)=>e['id']!=selected).toList();
    final name=current['name'] as String;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Card(color:colors.primaryContainer,child:Padding(padding:const EdgeInsets.all(16),
        child:Row(children:[
          EnsembleLogo(name:name,data:logos[selected],size:80),
          const SizedBox(width:16),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Selected ensemble',style:TextStyle(color:colors.onPrimaryContainer)),
            Text(name,style:Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight:FontWeight.w800,color:colors.onPrimaryContainer)),
          ])),
          Icon(Icons.check_circle,color:colors.onPrimaryContainer),
        ]))),
      if(other.isNotEmpty)ExpansionTile(
        key:const ValueKey('ensemble-switcher'),
        tilePadding:const EdgeInsets.symmetric(horizontal:8),
        title:Text('Switch ensemble (${ensembles.length})'),
        children:[
          Row(mainAxisAlignment:MainAxisAlignment.end,children:[
            IconButton(tooltip:'Ensemble list',onPressed:()=>onLayout(false),
              isSelected:!grid,icon:const Icon(Icons.view_list)),
            IconButton(tooltip:'Ensemble thumbnails',onPressed:()=>onLayout(true),
              isSelected:grid,icon:const Icon(Icons.grid_view)),
          ]),
          if(grid)GridView.builder(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),
            gridDelegate:const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent:210,mainAxisExtent:142,crossAxisSpacing:8,mainAxisSpacing:8),
            itemCount:other.length,itemBuilder:(context,i){
              final row=other[i],id=row['id'] as String,n=row['name'] as String;
              return Card(child:InkWell(borderRadius:BorderRadius.circular(12),
                onTap:onSelect==null?null:()=>onSelect!(id),
                child:Padding(padding:const EdgeInsets.all(8),child:Column(
                  mainAxisAlignment:MainAxisAlignment.center,children:[
                    EnsembleLogo(name:n,data:logos[id],size:60),
                    const SizedBox(height:8),Flexible(child:Text(n,textAlign:TextAlign.center,
                      maxLines:2,overflow:TextOverflow.ellipsis)),
                  ]))));
            })
          else for(final row in other)ListTile(
            leading:EnsembleLogo(name:row['name'] as String,data:logos[row['id']],size:44),
            title:Text(row['name'] as String),trailing:const Icon(Icons.chevron_right),
            onTap:onSelect==null?null:()=>onSelect!(row['id'] as String)),
        ]),
    ]);
  }
}
