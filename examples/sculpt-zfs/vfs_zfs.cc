/*
 * vfs_zfs.cc — Native Genode / Sculpt OS 26.10.1 VFS plugin backed by real OpenZFS 2.4.5
 *
 * Mountable directly inside any Sculpt OS `<vfs>` node:
 *   + dir zfs | + zfs | vdev: /tmp/tank.img | pool: tank | dataset: tank/sculpt | size_mb: 64 | compression: zstd
 *
 * Zero Linux kernel, zero VM: delegates POSIX file/directory operations to upstream
 * OpenZFS 2.4.5 libzpool (SPA + DMU + ZAP + ARC + Fletcher4 + ZSTD/LZ4 + CoW TXGs).
 */

/* Genode includes */
#include <vfs/file_system.h>
#include <vfs/env.h>
#include <base/attached_ram_dataspace.h>
#include <base/log.h>
#include <base/semaphore.h>
#include <util/reconstructible.h>

#include "vfs_zfs_backend.h"

namespace Vfs_zfs {

	using namespace Genode;
	using namespace Genode::Vfs;

	struct File_system;
}


struct Vfs_zfs::File_system : Genode::Vfs::File_system
{
	Genode::Env &_env;
	Allocator   &_alloc;
	Parent_fs   &_parent_fs;

	String<256> _vdev;
	String<128> _pool;
	String<256> _dataset;
	String<32>  _compression;
	uint64_t    _size_mb;
	bool        _readonly;

	Constructible<Attached_ram_dataspace> _ram_vdev { };
	zfs_vfs_ctx_t *_ctx = nullptr;

	/*
	 * Dedicated libc pthread worker synchronized via Genode Semaphores so OpenZFS
	 * libzpool (`pthread_self()`, `pthread_cond_wait()`, `txg_wait_synced()`) runs
	 * in valid non-main pthread context rather than on Libc's entrypoint kernel stack.
	 */
	struct Worker
	{
		Genode::Semaphore _req_sem  { 0 };
		Genode::Semaphore _done_sem { 0 };
		void (*_fn)(void *) = nullptr;
		void *_arg          = nullptr;
		bool _stop          = false;

		static void _entry(void *self)
		{
			static_cast<Worker *>(self)->_loop();
		}

		void _loop()
		{
			for (;;) {
				_req_sem.down();
				if (_stop)
					break;
				if (_fn)
					_fn(_arg);
				_done_sem.up();
			}
		}

		Worker()
		{
			zfs_vfs_start_worker(&_entry, this);
		}

		template <typename FN>
		void call(FN &&fn)
		{
			struct Box {
				FN &f;
				static void run(void *p) { static_cast<Box *>(p)->f(); }
			};
			Box box { fn };
			_fn  = &Box::run;
			_arg = &box;
			_req_sem.up();
			_done_sem.down();
		}
	};

	Constructible<Worker> _worker { };

	template <typename FN>
	void _run(FN &&fn)
	{
		if (!_worker.constructed())
			_worker.construct();
		_worker->call(fn);
	}

	bool _ensure_mounted()
	{
		if (_ctx)
			return true;

		/* Back `/mem/...` vdevs with a Genode RAM dataspace (zero Libc VFS re-entrancy) */
		if (Genode::strcmp(_vdev.string(), "/mem/", 5) == 0 && !_ram_vdev.constructed()) {
			size_t const bytes = (size_t)(_size_mb ? _size_mb : 64) * 1024UL * 1024UL;
			_ram_vdev.construct(_env.ram(), _env.rm(), bytes);
			zfs_vfs_register_mem_vdev(_vdev.string(), _ram_vdev->local_addr<void>(), bytes);
		}

		_run([&] () {
			_ctx = zfs_vfs_mount(_vdev.string(), _pool.string(), _dataset.string(),
			                     _size_mb, _compression.string(), _readonly ? 1 : 0);
		});
		return _ctx != nullptr;
	}

	struct File_channel : Vfs::File_channel
	{
		Allocator   &_alloc;
		File_system &_fs;
		uint64_t     _obj;

		File_channel(Allocator &alloc, Attr attr, File_system &fs, uint64_t obj)
		:
			Vfs::File_channel(attr), _alloc(alloc), _fs(fs), _obj(obj)
		{ }

		Read_result read(At const at, Byte_range_ptr const &dst) override
		{
			if (!_fs._ensure_mounted())
				return Read_error::DENIED;
			int rc = -1;
			size_t got = 0;
			_fs._run([&] () {
				rc = zfs_vfs_read(_fs._ctx, _obj, at.pos, dst.start, dst.num_bytes, &got);
			});
			if (rc != 0)
				return Read_error::DENIED;
			return got;
		}

		Write_result write(At const at, Const_byte_range_ptr const &src) override
		{
			if (!writeable || !_fs._ensure_mounted())
				return Write_error::DENIED;
			int rc = -1;
			_fs._run([&] () {
				rc = zfs_vfs_write(_fs._ctx, _obj, at.pos, src.start, src.num_bytes);
			});
			if (rc != 0)
				return Write_error::DENIED;
			return src.num_bytes;
		}

		Resize_result resize(file_size size) override
		{
			if (!writeable || !_fs._ensure_mounted())
				return Resize_result::DENIED;
			int rc = -1;
			_fs._run([&] () {
				rc = zfs_vfs_truncate(_fs._ctx, _obj, size);
			});
			return rc == 0 ? Resize_result::OK : Resize_result::DENIED;
		}

		Sync_result sync() override
		{
			if (_fs._ctx)
				_fs._run([&] () { zfs_vfs_sync(_fs._ctx); });
			return Sync_result::OK;
		}

		bool read_ready()  const override { return true; }
		bool write_ready() const override { return writeable; }

		void destruct() override
		{
			if (writeable && _fs._ctx)
				_fs._run([&] () { zfs_vfs_sync(_fs._ctx); });
			destroy(_alloc, this);
		}
	};

	struct Dir_channel : Vfs::Dir_channel
	{
		Allocator            &_alloc;
		File_system          &_fs;
		String<MAX_PATH_LEN>  _path;

		Dir_channel(Allocator &alloc, File_system &fs, char const *path)
		:
			_alloc(alloc), _fs(fs), _path(path ? path : "/")
		{ }

		Read_dir_result read_dir(At const at, Dirent_range_ptr const &dst) override
		{
			if (!_fs._ensure_mounted())
				return Read_dir_error::DENIED;
			unsigned written = 0;
			_fs._run([&] () {
				for (unsigned i = 0; i < dst.num_entries; i++) {
					char name_buf[Dirent::Name::MAX_LEN] { };
					int is_dir = 0;
					int rc = zfs_vfs_readdir(_fs._ctx, _path.string(), at.pos + i,
					                         name_buf, sizeof(name_buf), &is_dir);
					if (rc != 0)
						break;
					dst.start[written].type = is_dir ? Dirent_type::DIRECTORY : Dirent_type::FILE;
					dst.start[written].rwx  = is_dir ? Node_rwx::rwx() : Node_rwx::rw();
					dst.start[written].name = Dirent::Name(name_buf);
					written++;
				}
			});
			return written;
		}

		void destruct() override { destroy(_alloc, this); }
	};

	File_system(Vfs::Env &vfs_env, Parent_fs &parent_fs, Node const &config)
	:
		Genode::Vfs::File_system(Ident::from_node(config)),
		_env(vfs_env.env()),
		_alloc(vfs_env.alloc()),
		_parent_fs(parent_fs),
		_vdev(config.attribute_value("vdev", String<256>("/mem/tank"))),
		_pool(config.attribute_value("pool", String<128>("tank"))),
		_dataset(config.attribute_value("ds", config.attribute_value("dataset", String<256>("tank/sculpt")))),
		_compression(config.attribute_value("compression", String<32>("zstd"))),
		_size_mb(config.attribute_value("size_mb", 64UL)),
		_readonly(config.attribute_value("readonly", false))
	{ }

	~File_system()
	{
		if (_ctx) {
			_run([&] () {
				zfs_vfs_unmount(_ctx);
				_ctx = nullptr;
			});
		}
		if (_worker.constructed()) {
			_worker->_stop = true;
			_worker->_req_sem.up();
		}
	}

	void destruct() override { destroy(_alloc, this); }

	Open_result open(char const *path, Open_attr attr, Allocator &alloc) override
	{
		if (!_ensure_mounted())
			return Open_error::DENIED;
		if ((attr.writeable || attr.create) && _readonly)
			return Open_error::DENIED;

		int rc = -1;
		uint64_t obj = 0;
		_run([&] () {
			rc = zfs_vfs_open_file(_ctx, path, attr.create ? 1 : 0, &obj);
		});
		if (rc != 0)
			return Open_error::DENIED;

		try {
			return *new (alloc)
				File_channel(alloc, { .writeable = attr.writeable }, *this, obj);
		}
		catch (Genode::Out_of_ram)  { return Open_error::OUT_OF_RAM; }
		catch (Genode::Out_of_caps) { return Open_error::OUT_OF_CAPS; }
	}

	Opendir_result opendir(char const *path, Allocator &alloc) override
	{
		if (!_ensure_mounted())
			return Opendir_error::DENIED;

		int rc = -1, is_dir = 0;
		_run([&] () {
			rc = zfs_vfs_stat(_ctx, path, &is_dir, nullptr);
		});
		if (rc != 0 || !is_dir)
			return Opendir_error::DENIED;

		try {
			return *new (alloc) Dir_channel(alloc, *this, path);
		}
		catch (Genode::Out_of_ram)  { return Opendir_error::OUT_OF_RAM; }
		catch (Genode::Out_of_caps) { return Opendir_error::OUT_OF_CAPS; }
	}

	Stat_result stat(char const *path, Stat &out) override
	{
		if (!_ensure_mounted())
			return Stat_result::DENIED;

		int rc = -1, is_dir = 0;
		uint64_t size = 0;
		_run([&] () {
			rc = zfs_vfs_stat(_ctx, path, &is_dir, &size);
		});
		if (rc != 0)
			return Stat_result::DENIED;

		out.size              = size;
		out.type              = is_dir ? Dirent_type::DIRECTORY : Dirent_type::FILE;
		out.rwx               = _readonly ? Node_rwx::ro() : (is_dir ? Node_rwx::rwx() : Node_rwx::rw());
		out.modification_time = { 0 };
		return Stat_result::OK;
	}

	Mkdir_result mkdir(char const *path, Timestamp) override
	{
		if (!_ensure_mounted() || _readonly)
			return Mkdir_result::DENIED;
		int rc = -1;
		_run([&] () { rc = zfs_vfs_mkdir(_ctx, path); });
		if (rc == 0) return Mkdir_result::CREATED;
		if (rc == 1) return Mkdir_result::UPDATED;
		return Mkdir_result::DENIED;
	}

	unsigned num_dirent(char const *path) override
	{
		if (!_ensure_mounted())
			return 0;
		unsigned n = 0;
		_run([&] () { n = zfs_vfs_num_dirent(_ctx, path); });
		return n;
	}

	bool directory(char const *path) override
	{
		if (!_ensure_mounted())
			return false;
		int rc = -1, is_dir = 0;
		_run([&] () { rc = zfs_vfs_stat(_ctx, path, &is_dir, nullptr); });
		return rc == 0 && is_dir != 0;
	}

	bool dir_entry_exists(char const *path) override
	{
		if (!_ensure_mounted())
			return false;
		int rc = -1;
		_run([&] () { rc = zfs_vfs_stat(_ctx, path, nullptr, nullptr); });
		return rc == 0;
	}

	Follow_result follow(char const *, Byte_range_ptr const &) override
	{
		return Follow_error::NO_SYMLINK;
	}

	Unlink_result unlink(char const *path) override
	{
		if (!_ensure_mounted() || _readonly)
			return Unlink_result::DENIED;
		int rc = -1;
		_run([&] () { rc = zfs_vfs_unlink(_ctx, path); });
		return rc == 0 ? Unlink_result::OK : Unlink_result::DENIED;
	}

	Rename_result rename(char const *from, char const *to) override
	{
		if (!_ensure_mounted() || _readonly)
			return Rename_result::DENIED;
		int rc = -1;
		_run([&] () { rc = zfs_vfs_rename(_ctx, from, to); });
		return rc == 0 ? Rename_result::OK : Rename_result::DENIED;
	}
};


extern "C" Genode::Vfs::File_system::Factory *vfs_file_system_factory(void)
{
	using namespace Genode;

	struct Factory : Vfs::File_system::Factory
	{
		using Fs = Vfs_zfs::File_system;

		Instance::Attempt create(Vfs::Env &env, Vfs::Parent_fs &parent_fs,
		                         Node const &node) override
		{
			return { *this, { *new (env.alloc()) Fs(env, parent_fs, node) } };
		}

		void _free(Instance &instance) override { instance.fs.destruct(); }
	};

	static Factory factory;
	return &factory;
}
