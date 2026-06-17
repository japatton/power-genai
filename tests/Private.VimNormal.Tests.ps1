BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '_helpers\TestHelpers.psm1') -Force -Global
    Import-PowerGenAIForTest
}

Describe 'Step-GenAIVimNormal' {
    It 'l and h move the cursor, clamped to len-1' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$m='Normal',$o=@{})
                $s = @{ Buffer=$b; Cursor=$c; HistoryIndex=0; Tabbed=$false; VimMode=$m
                        PendingOp=''; Pending=''; Count=0; VisualAnchor=-1; Register=''
                        UndoBuffer=$null; UndoCursor=0 }
                foreach ($k in $o.Keys) { $s[$k]=$o[$k] }; $s }
            $r = Step-GenAIVimNormal -State (& $mk 'abc' 0) -Vk 76 -Char 'l'   # l
            $r.Cursor | Should -Be 1
            $r = Step-GenAIVimNormal -State (& $mk 'abc' 2) -Vk 76 -Char 'l'   # clamp at 2
            $r.Cursor | Should -Be 2
            $r = Step-GenAIVimNormal -State (& $mk 'abc' 2) -Vk 72 -Char 'h'   # h
            $r.Cursor | Should -Be 1
        }
    }
    It 'Esc from Insert is handled by the line editor, not here; Esc in Visual returns to Normal' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$m,$o=@{}) $s=@{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode=$m;PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }; foreach($k in $o.Keys){$s[$k]=$o[$k]}; $s }
            $r = Step-GenAIVimNormal -State (& $mk 'abc' 1 'Visual' @{ VisualAnchor = 0 }) -Vk 27 -Char ([char]27)
            $r.VimMode | Should -Be 'Normal'
            $r.VisualAnchor | Should -Be -1
        }
    }
    It 'i/a/I/A enter Insert at the right cursor' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c) @{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 } }
            (Step-GenAIVimNormal -State (& $mk 'abc' 1) -Vk 73 -Char 'i').VimMode | Should -Be 'Insert'
            (Step-GenAIVimNormal -State (& $mk 'abc' 1) -Vk 65 -Char 'a').Cursor  | Should -Be 2
            (Step-GenAIVimNormal -State (& $mk 'abc' 1) -Vk 65 -Char 'A').Cursor  | Should -Be 3
            (Step-GenAIVimNormal -State (& $mk '  ab' 3) -Vk 73 -Char 'I').Cursor | Should -Be 2
        }
    }
    It 'x deletes under the cursor (count-aware); D deletes to end' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$o=@{}) $s=@{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }; foreach($k in $o.Keys){$s[$k]=$o[$k]}; $s }
            (Step-GenAIVimNormal -State (& $mk 'abc' 0) -Vk 88 -Char 'x').Buffer | Should -Be 'bc'
            (Step-GenAIVimNormal -State (& $mk 'abcd' 0 @{ Count = 2 }) -Vk 88 -Char 'x').Buffer | Should -Be 'cd'
            (Step-GenAIVimNormal -State (& $mk 'abcd' 1) -Vk 68 -Char 'D').Buffer | Should -Be 'a'
        }
    }
    It 'dw deletes a word; dd deletes the whole line; both fill the register' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$o=@{}) $s=@{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }; foreach($k in $o.Keys){$s[$k]=$o[$k]}; $s }
            $dw = Step-GenAIVimNormal -State (& $mk 'foo bar' 0 @{ PendingOp = 'd' }) -Vk 87 -Char 'w'
            $dw.Buffer | Should -Be 'bar'
            $dd = Step-GenAIVimNormal -State (& $mk 'hello' 2 @{ PendingOp = 'd' }) -Vk 68 -Char 'd'
            $dd.Buffer | Should -Be ''
            $dd.Register | Should -Be 'hello'
        }
    }
    It 'cw deletes a word and switches to Insert' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$o=@{}) $s=@{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }; foreach($k in $o.Keys){$s[$k]=$o[$k]}; $s }
            $cw = Step-GenAIVimNormal -State (& $mk 'foo bar' 0 @{ PendingOp = 'c' }) -Vk 87 -Char 'w'
            $cw.Buffer | Should -Be 'bar'
            $cw.VimMode | Should -Be 'Insert'
        }
    }
    It 'operator key sets PendingOp without mutating' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c) @{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 } }
            $r = Step-GenAIVimNormal -State (& $mk 'foo bar' 0) -Vk 68 -Char 'd'
            $r.PendingOp | Should -Be 'd'
            $r.Buffer | Should -Be 'foo bar'
        }
    }
    It 'counts accumulate then apply (3l)' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c) @{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 } }
            $r = Step-GenAIVimNormal -State (& $mk 'abcdef' 0) -Vk 51 -Char '3'
            $r.Count | Should -Be 3
            $r2 = Step-GenAIVimNormal -State $r -Vk 76 -Char 'l'
            $r2.Cursor | Should -Be 3
            $r2.Count | Should -Be 0
        }
    }
    It 'f sets a pending find, then the next char resolves it' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c) @{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 } }
            $r = Step-GenAIVimNormal -State (& $mk 'abcxe' 0) -Vk 70 -Char 'f'
            $r.Pending | Should -Be 'f'
            $r2 = Step-GenAIVimNormal -State $r -Vk 88 -Char 'x'
            $r2.Cursor | Should -Be 3
        }
    }
    It 'dt<char> deletes up to before the target' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$o=@{}) $s=@{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }; foreach($k in $o.Keys){$s[$k]=$o[$k]}; $s }
            $r = Step-GenAIVimNormal -State (& $mk 'abcZdef' 0 @{ PendingOp = 'd' }) -Vk 84 -Char 't'
            $r.Pending | Should -Be 't'
            $r2 = Step-GenAIVimNormal -State $r -Vk 90 -Char 'Z'
            $r2.Buffer | Should -Be 'Zdef'
        }
    }
    It 'Visual v then l selects, then d deletes the inclusive range' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c) @{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 } }
            $v  = Step-GenAIVimNormal -State (& $mk 'abcdef' 1) -Vk 86 -Char 'v'
            $v.VimMode | Should -Be 'Visual'; $v.VisualAnchor | Should -Be 1
            $v2 = Step-GenAIVimNormal -State $v -Vk 76 -Char 'l'   # extend to 2
            $v3 = Step-GenAIVimNormal -State $v2 -Vk 68 -Char 'd'  # delete [1..2]
            $v3.Buffer | Should -Be 'adef'
            $v3.VimMode | Should -Be 'Normal'
        }
    }
    It 'p pastes the register after the cursor' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$o=@{}) $s=@{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }; foreach($k in $o.Keys){$s[$k]=$o[$k]}; $s }
            $r = Step-GenAIVimNormal -State (& $mk 'ac' 0 @{ Register = 'b' }) -Vk 80 -Char 'p'
            $r.Buffer | Should -Be 'abc'
        }
    }
    It 'u undoes the last change and toggles back (redo)' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c) @{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 } }
            $x = Step-GenAIVimNormal -State (& $mk 'abc' 0) -Vk 88 -Char 'x'   # 'bc', undo='abc'
            $x.Buffer | Should -Be 'bc'
            $u = Step-GenAIVimNormal -State $x -Vk 85 -Char 'u'
            $u.Buffer | Should -Be 'abc'
            $u2 = Step-GenAIVimNormal -State $u -Vk 85 -Char 'u'
            $u2.Buffer | Should -Be 'bc'
        }
    }
    It 'Enter submits from Normal mode' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c) @{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 } }
            (Step-GenAIVimNormal -State (& $mk 'hello' 0) -Vk 13 -Char ([char]13)).Action | Should -Be 'Submit'
        }
    }
    It 'does not mutate the input state' {
        InModuleScope PowerGenAI {
            $s = @{ Buffer='abc';Cursor=0;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }
            $null = Step-GenAIVimNormal -State $s -Vk 88 -Char 'x'
            $s.Buffer | Should -Be 'abc'
        }
    }
    It 'r followed by Esc cancels the replace (no control char injected)' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$o=@{}) $s=@{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }; foreach($k in $o.Keys){$s[$k]=$o[$k]}; $s }
            $rp = Step-GenAIVimNormal -State (& $mk 'abc' 0) -Vk 82 -Char 'r'   # r -> pending
            $rp.Pending | Should -Be 'r'
            $esc = Step-GenAIVimNormal -State $rp -Vk 27 -Char ([char]27)
            $esc.Buffer | Should -Be 'abc'
            $esc.Pending | Should -Be ''
        }
    }
    It 'r followed by Enter cancels (does not corrupt the buffer or submit)' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$o=@{}) $s=@{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }; foreach($k in $o.Keys){$s[$k]=$o[$k]}; $s }
            $rp = Step-GenAIVimNormal -State (& $mk 'abc' 0 @{ Pending = 'r' }) -Vk 13 -Char ([char]13)
            $rp.Buffer | Should -Be 'abc'
            $rp.Action | Should -Be 'Continue'
            $rp.Pending | Should -Be ''
        }
    }
    It 'r replaces the char under the cursor with a printable key' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$o=@{}) $s=@{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }; foreach($k in $o.Keys){$s[$k]=$o[$k]}; $s }
            $rp = Step-GenAIVimNormal -State (& $mk 'abc' 0 @{ Pending = 'r' }) -Vk 90 -Char 'Z'
            $rp.Buffer | Should -Be 'Zbc'
        }
    }
    It 'f followed by Esc cancels the pending find (cursor unmoved)' {
        InModuleScope PowerGenAI {
            $mk = { param($b,$c,$o=@{}) $s=@{ Buffer=$b;Cursor=$c;HistoryIndex=0;Tabbed=$false;VimMode='Normal';PendingOp='';Pending='';Count=0;VisualAnchor=-1;Register='';UndoBuffer=$null;UndoCursor=0 }; foreach($k in $o.Keys){$s[$k]=$o[$k]}; $s }
            $fp = Step-GenAIVimNormal -State (& $mk 'abcde' 1 @{ Pending = 'f' }) -Vk 27 -Char ([char]27)
            $fp.Cursor | Should -Be 1
            $fp.Pending | Should -Be ''
        }
    }
}
