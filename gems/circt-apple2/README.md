# circt-apple2

Apple II system and peripheral models.

```ruby
require 'circt/examples/apple2'

apple = CIRCT::Examples::Apple2::Apple2.new('apple2')
```

Hardware uses the Rust graph interpreter from IRB or a script. Software
callbacks run in Ruby. For compilation or compiled simulation,
add the matching `circt` SDK and the pinned CIRCT tools. ROMs and other
software images are external inputs.
